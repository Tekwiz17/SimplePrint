import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

enum Manufacturer {
    static let domains = ["HP":["hp.com"],"Canon":["canon.com","canon.jp","canon-europe.com"],"Epson":["epson.com","epson.net","epson-europe.com"],"Brother":["brother.com","brother.co.jp"]]
    static let publishers = ["HP":["HP Inc.","Hewlett-Packard Company","HP Inc"],"Canon":["Canon Inc.","CANON INC."],"Epson":["SEIKO EPSON CORPORATION","Seiko Epson Corporation"],"Brother":["Brother Industries, LTD.","Brother Industries, Ltd."]]
    static func allowed(_ url:URL, brand:String) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, (url.port ?? 443) == 443 else { return false }
        return domains[brand]?.contains(where:{host == $0 || host.hasSuffix("."+$0)}) == true
    }
    static func signer(_ report:String,brand:String) -> String? {
        let prefix = "1. Developer ID Installer: "
        guard let line = report.components(separatedBy:"\n").map({$0.trimmingCharacters(in:.whitespaces)}).first(where:{$0.hasPrefix(prefix)}) else { return nil }
        let name = String(line.dropFirst(prefix.count))
        guard name.range(of:" \\([A-Z0-9]{10}\\)$",options:.regularExpression) != nil,
              publishers[brand]?.contains(where:{$0.caseInsensitiveCompare(String(name.dropLast(13))) == .orderedSame}) == true else { return nil }
        return name
    }
    static func driverPayload(_ paths:String) -> Bool {
        paths.lowercased().split(separator:"\n").contains {
            $0.contains("library/printers/") && ($0.hasSuffix(".ppd") || $0.hasSuffix(".ppd.gz") || $0.contains(".driver/") || $0.contains(".printerdriver/"))
        }
    }
}

final class VendorRedirect:NSObject,URLSessionTaskDelegate {
    let brand:String
    init(_ name:String) { brand = name }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map { Manufacturer.allowed($0,brand:brand) } == true ? request : nil)
    }
}

final class ReviewedPackage {
    let folder:URL
    let signer:String
    let digest:String
    let filename:String
    var file:URL { folder.appendingPathComponent("driver.pkg") }
    init(_ directory:URL,_ publisher:String,_ hash:String,_ name:String) {
        folder = directory; signer = publisher; digest = hash; filename = name
    }
    deinit { try? FileManager.default.removeItem(at:folder) }
    static func prepare(_ url:URL,brand:String) async throws -> ReviewedPackage {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        var keep = false
        defer { if !keep { try? fm.removeItem(at:dir) } }
        let source:URL
        if url.isFileURL { source = url }
        else {
            guard Manufacturer.allowed(url,brand:brand) else { throw Failure("Use a direct HTTPS link from \(brand).") }
            let session = URLSession(configuration:.ephemeral,delegate:VendorRedirect(brand),delegateQueue:nil)
            defer { session.invalidateAndCancel() }
            let (file,response) = try await session.download(from:url)
            guard let end = response.url, Manufacturer.allowed(end,brand:brand),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("The download did not finish on a supported manufacturer domain.") }
            let name = response.suggestedFilename ?? end.lastPathComponent
            let ext = (name as NSString).pathExtension.lowercased()
            guard ["pkg","dmg"].contains(ext) else { throw Failure("Use a direct PKG or DMG link, not a support page.") }
            source = dir.appendingPathComponent("download."+ext)
            try fm.moveItem(at:file,to:source)
        }
        let pkg = dir.appendingPathComponent("driver.pkg")
        var original = source.lastPathComponent
        if source.pathExtension.lowercased() == "dmg" {
            let mount = dir.appendingPathComponent("volume")
            try fm.createDirectory(at:mount,withIntermediateDirectories:false)
            try run("/usr/bin/hdiutil",["attach","-readonly","-nobrowse","-noautoopen","-mountpoint",mount.path,source.path])
            defer { try? run("/usr/bin/hdiutil",["detach",mount.path]) }
            let packages = try fm.contentsOfDirectory(at:mount,includingPropertiesForKeys:nil,options:.skipsHiddenFiles).filter{$0.pathExtension.lowercased() == "pkg"}
            guard packages.count == 1,let item = packages.first,
                  try item.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]).isRegularFile == true,
                  item.resolvingSymlinksInPath().deletingLastPathComponent().path == mount.resolvingSymlinksInPath().path else {
                throw Failure("Choose a disk image containing one standalone printer PKG at the top level.")
            }
            original = item.lastPathComponent
            try fm.copyItem(at:item,to:pkg)
        } else { try fm.copyItem(at:source,to:pkg) }
        let metadata = try pkg.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard metadata.isRegularFile == true,metadata.isSymbolicLink != true,let bytes = metadata.fileSize,bytes <= 600_000_000 else { throw Failure("Unsupported package file or size.") }
        let hash = SHA256.hash(data:try Data(contentsOf:pkg,options:.mappedIfSafe)).map { String(format:"%02x",$0) }.joined()
        let report = try run("/usr/sbin/pkgutil",["--check-signature",pkg.path])
        guard let signer = Manufacturer.signer(report,brand:brand) else { throw Failure("Couldn’t verify the \(brand) installer identity.") }
        try run("/usr/sbin/spctl",["--assess","--type","install",pkg.path])
        let paths = try run("/usr/sbin/pkgutil",["--payload-files",pkg.path])
        guard Manufacturer.driverPayload(paths) else { throw Failure("No supported printer driver files found. Select a standalone printer package.") }
        keep = true
        return ReviewedPackage(dir,signer,hash,original)
    }
    func install() throws {
        // Verify the private root-owned copy again before installation.
        let shell = """
        set -eu
        umask 077
        dir=$(/usr/bin/mktemp -d /private/tmp/simpleprint.XXXXXXXX)
        trap '/bin/rm -f "$dir/driver.pkg" ; /bin/rmdir "$dir"' EXIT
        /bin/cp "$1" "$dir/driver.pkg"
        actual=$(/usr/bin/shasum -a 256 "$dir/driver.pkg" | /usr/bin/cut -d ' ' -f 1)
        [ "$actual" = "$2" ] || exit 1
        /usr/sbin/spctl --assess --type install "$dir/driver.pkg"
        /usr/sbin/installer -pkg "$dir/driver.pkg" -target /
        """
        let script = "on run argv\n do shell script \"/bin/sh -c \" & quoted form of (item 1 of argv) & \" sh \" & quoted form of (item 2 of argv) & \" \" & quoted form of (item 3 of argv) with administrator privileges\nend run"
        try run("/usr/bin/osascript",["-e",script,shell,file.path,digest])
    }
}

struct VendorInstaller:View {
    let record:DriverRecord
    @ObservedObject var store:DriverStore
    @State private var link = ""
    @State private var reviewed:ReviewedPackage?
    @State private var confirming = false
    @State private var expanded = false
    var body:some View {
        DisclosureGroup("Manufacturer package",isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:10) {
                if let package = reviewed {
                    Text(package.filename).fontWeight(.medium)
                    Label(package.signer,systemImage:"checkmark.seal").textSelection(.enabled)
                    Text("Confirm this package supports \(record.id) and your macOS version. The publisher check cannot verify model compatibility.").font(.callout)
                    HStack {
                        Button("Discard") { reviewed = nil; store.status = "" }
                        Spacer()
                        Button("Install…") { confirming = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    TextField("Direct \(record.brand) HTTPS link to a PKG or DMG",text:$link).textFieldStyle(.roundedBorder)
                    HStack {
                        Button("Choose File…") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = ["pkg","dmg"].compactMap { UTType(filenameExtension:$0) }
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK,let url = panel.url { review(url) }
                        }
                        Spacer()
                        Button("Download & Check") {
                            guard let url = URL(string:link.trimmingCharacters(in:.whitespacesAndNewlines)), !url.isFileURL else { store.status = "Enter a manufacturer HTTPS link."; return }
                            review(url)
                        }.disabled(link.isEmpty)
                    }
                    Text("Use a signed printer driver package or a disk image with one PKG. Setup apps and firmware files aren’t supported.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical,8)
        }.disabled(store.busy)
        .alert("Install driver for all users?",isPresented:$confirming) {
            Button("Cancel",role:.cancel) {}
            Button("Install") { if let package = reviewed { install(package) } }
        } message: { Text(confirmation) }
    }
    private var confirmation:String {
        guard let item = reviewed else { return "" }
        let warning = "Only proceed if you trust the package and have reviewed the manufacturer’s terms. macOS will ask for administrator approval."
        return [item.filename,item.signer,warning].joined(separator:"\n")
    }
    func review(_ url:URL) {
        store.busy = true
        store.status = url.isFileURL ? "Checking package…" : "Downloading and checking package…"
        app.setupTasks += 1
        Task { @MainActor in
            defer { store.busy = false; app.setupTasks -= 1 }
            do {
                reviewed = try await ReviewedPackage.prepare(url,brand:record.brand)
                link = ""
                store.status = "Package ready for review."
            } catch { store.status = String(error.localizedDescription.prefix(360)) }
        }
    }
    func install(_ package:ReviewedPackage) {
        store.busy = true
        store.status = "Installing printer software…"
        app.setupTasks += 1
        Task { @MainActor in
            defer { store.busy = false; app.setupTasks -= 1 }
            do {
                try await Task.detached { try package.install() }.value
                reviewed = nil
                await store.inspect()
                store.status = (store.local[record.id] ?? []).isEmpty ? "Installer finished. No exact model match reported by macOS." : "Installer finished. A matching driver is available."
            } catch { store.status = String(error.localizedDescription.prefix(360)) }
        }
    }
}
