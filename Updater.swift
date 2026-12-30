import SwiftUI
import CryptoKit
import Darwin

struct ReleaseInfo:Decodable {
    struct Asset:Decodable {
        let name:String
        let size:Int
        let digest:String?
        let browser_download_url:String
    }
    let body:String?
    let tag_name:String
    let draft:Bool
    let prerelease:Bool
    let assets:[Asset]
    static let base = "https://github.com/Tekwiz17/SimplePrint/releases"
    var version:String { String(tag_name.dropFirst()) }
    static func parts(_ value:String) -> [Int]? {
        let pieces = value.components(separatedBy:".")
        let numbers = pieces.compactMap { Int($0) }
        guard pieces.count == 3, numbers.count == 3, numbers.allSatisfy({$0 >= 0}),
              numbers.map({String($0)}) == pieces else { return nil }
        return numbers
    }
    func newer(than current:String) throws -> Bool {
        guard !draft, !prerelease, tag_name.hasPrefix("v"),
              let next = Self.parts(version), let old = Self.parts(current) else {
            throw Failure("This release doesn’t have a stable version number.")
        }
        return old.lexicographicallyPrecedes(next)
    }
    func archive() throws -> Asset {
        guard Self.parts(version) != nil, tag_name == "v"+version,
              let asset = assets.first(where:{$0.name == "SimplePrint.zip"}),
              (1...100_000_000).contains(asset.size),
              asset.browser_download_url == Self.base+"/download/"+tag_name+"/SimplePrint.zip",
              asset.digest?.range(of:"^sha256:[a-f0-9]{64}$",options:.regularExpression) != nil
        else { throw Failure("The release is missing a verifiable SimplePrint archive.") }
        return asset
    }
}

enum PackageCheck {
    static func digest(_ data:Data) -> String {
        "sha256:" + SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
    static func extract(_ data:Data,asset:ReleaseInfo.Asset,version:String,in root:URL) throws -> URL {
        guard data.count == asset.size, digest(data) == asset.digest else { throw Failure("Download checksum mismatch.") }
        let zip = root.appendingPathComponent("SimplePrint.zip")
        try data.write(to:zip,options:.withoutOverwriting)
        defer { try? FileManager.default.removeItem(at:zip) }
        try run("/usr/bin/ditto",["-x","-k",zip.path,root.path])
        let bundle = root.appendingPathComponent("SimplePrint.app")
        let info = bundle.appendingPathComponent("Contents/Info.plist")
        guard bundle.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().appendingPathComponent("SimplePrint.app").path,
              let plist = NSDictionary(contentsOf:info),
              plist["CFBundleIdentifier"] as? String == "com.tekwiz17.SimplePrint",
              plist["CFBundleExecutable"] as? String == "SimplePrint",
              plist["CFBundleShortVersionString"] as? String == version else { throw Failure("Unexpected app or version in the update.") }
        try run("/usr/bin/codesign",["--verify","--deep","--strict",bundle.path])
        try ScanHelper.verify(bundle.appendingPathComponent(ScanHelper.relativePath),version:version)
        return bundle
    }
    static func swap(_ old:URL,_ new:URL) throws {
        guard renamex_np(old.path,new.path,UInt32(RENAME_SWAP)) == 0 else {
            throw Failure("Couldn’t replace SimplePrint. Check write access to Applications or install the GitHub release manually.")
        }
    }
    static func verifyBuild(_ path:String, version:String) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let data = try Data(contentsOf:URL(fileURLWithPath:path))
        let url = ReleaseInfo.base+"/download/v"+version+"/SimplePrint.zip"
        let asset = ReleaseInfo.Asset(name:"SimplePrint.zip",size:data.count,digest:digest(data),browser_download_url:url)
        let release = ReleaseInfo(body:nil,tag_name:"v"+version,draft:false,prerelease:false,assets:[asset])
        let good = try release.archive()
        precondition((try? extract(Data(),asset:good,version:version,in:root)) == nil)
        let extracted = try extract(data,asset:good,version:version,in:root)
        let staged = root.appendingPathComponent("payload")
        try fm.moveItem(at:extracted,to:staged)
        precondition(!fm.fileExists(atPath:extracted.path))
        let target = root.appendingPathComponent("Old.app")
        try fm.createDirectory(at:target,withIntermediateDirectories:false)
        try swap(target,staged)
        precondition(fm.fileExists(atPath:target.appendingPathComponent("Contents/Info.plist").path))
        try ScanHelper.test(host:target,version:version,root:root)
        try swap(target,staged)
        precondition(fm.fileExists(atPath:staged.appendingPathComponent("Contents/Info.plist").path))
        precondition(ReleaseInfo.parts("0.2.9")!.lexicographicallyPrecedes(ReleaseInfo.parts("0.2.10")!))
        precondition(ReleaseInfo.parts("0.2.7-beta") == nil)
        precondition((try? release.newer(than:version)) == false)
    }
}

@MainActor final class UpdateCenter:ObservableObject {
    static let shared = UpdateCenter()
    @Published var release:ReleaseInfo?
    @Published var busy = false
    @Published var message = ""
    @Published var checked = UserDefaults.standard.object(forKey:"checkedRelease") as? Date
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
    private let session = URLSession(configuration:.ephemeral)
    static func clearPrevious(_ current:String) {
        let fm = FileManager.default
        guard let support = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask).first,
              let version = ReleaseInfo.parts(current) else { return }
        let root = support.appendingPathComponent("SimplePrint/Backups")
        guard root.resolvingSymlinksInPath().path == support.resolvingSymlinksInPath().appendingPathComponent("SimplePrint/Backups").path,
              let dirs = try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) else { return }
        for dir in dirs where UUID(uuidString:dir.lastPathComponent) != nil {
            let old = dir.appendingPathComponent("SimplePrint.app")
            guard old.resolvingSymlinksInPath().path == old.standardizedFileURL.path,
                  old.path != Bundle.main.bundleURL.resolvingSymlinksInPath().path,
                  let plist = NSDictionary(contentsOf:old.appendingPathComponent("Contents/Info.plist")),
                  plist["CFBundleIdentifier"] as? String == "com.tekwiz17.SimplePrint",
                  plist["CFBundleExecutable"] as? String == "SimplePrint",
                  let v = plist["CFBundleShortVersionString"] as? String,
                  let parts = ReleaseInfo.parts(v), !version.lexicographicallyPrecedes(parts) else { continue }
            guard !NSWorkspace.shared.runningApplications.contains(where:{
                $0.bundleURL?.resolvingSymlinksInPath().path == old.path
            }) else { continue }
            try? fm.removeItem(at:old)
            _ = rmdir(dir.path)
        }
    }
    func schedule() {
        let current = version
        Self.clearPrevious(current)
        UserDefaults.standard.removeObject(forKey:"lastBackup")
        Task {
            while !Task.isCancelled {
                if UserDefaults.standard.bool(forKey:"dailyUpdates"), Date().timeIntervalSince(checked ?? .distantPast) >= 86400 || (release == nil && UserDefaults.standard.bool(forKey:"releasePending")) { check() }
                try? await Task.sleep(nanoseconds:3_600_000_000_000)
            }
        }
    }
    func check() {
        guard !busy else { return }
        busy = true
        message = "Checking GitHub Releases…"
        Task {
            defer { busy = false }
            do {
                let url = URL(string:"https://api.github.com/repos/Tekwiz17/SimplePrint/releases/latest")!
                var request = URLRequest(url:url,timeoutInterval:20)
                request.setValue("SimplePrint/"+version,forHTTPHeaderField:"User-Agent")
                let (data,response) = try await session.data(for:request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("GitHub couldn’t check for updates. Try again later.") }
                let item = try JSONDecoder().decode(ReleaseInfo.self,from:data)
                let newer = try item.newer(than:version)
                if newer { _ = try item.archive() }
                release = newer ? item : nil
                UserDefaults.standard.set(newer,forKey:"releasePending")
                checked = Date()
                UserDefaults.standard.set(checked,forKey:"checkedRelease")
                message = newer ? "Version \(item.version) is available." : "SimplePrint is up to date."
            } catch { message = error.localizedDescription }
        }
    }
    func install() {
        guard !busy, let item = release else { return }
        busy = true
        message = "Downloading SimplePrint \(item.version)…"
        Task {
            defer { busy = false }
            let fm = FileManager.default
            var staging:URL?
            defer { if let staging { try? fm.removeItem(at:staging) } }
            do {
                let target = Bundle.main.bundleURL
                guard target.lastPathComponent == "SimplePrint.app", !target.path.contains("/AppTranslocation/"),
                      fm.isWritableFile(atPath:target.deletingLastPathComponent().path) else {
                    throw Failure("Move SimplePrint.app to a writable Applications folder and reopen it.")
                }
                guard try item.newer(than:version) else { throw Failure("Already up to date.") }
                let asset = try item.archive()
                let (data,response) = try await session.data(from:URL(string:asset.browser_download_url)!)
                guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else { throw Failure("Download failed.") }
                message = "Verifying download…"
                let folder = target.deletingLastPathComponent().appendingPathComponent(".SimplePrint-"+UUID().uuidString+".noindex")
                try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                staging = folder
                let staged = try await Task.detached {
                    try PackageCheck.extract(data,asset:asset,version:item.version,in:folder)
                }.value
                guard !app.windows.contains(where:{$0 !== app.prefs && $0 !== app.standby}),
                      app.setupTasks == 0 else { throw Failure("Finish open print jobs or printer setup, then try again.") }
                guard !ScanHelper.running else { throw Failure("Save your scans and quit SimpleScan, then update again.") }
                let restart = Process()
                restart.executableURL = URL(fileURLWithPath:"/bin/sh")
                restart.arguments = ["-c","while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"","SimplePrint",String(ProcessInfo.processInfo.processIdentifier),target.path]
                // Never swap the old executable into a discoverable .app path.
                let payload = folder.appendingPathComponent("payload")
                try fm.moveItem(at:staged,to:payload)
                try PackageCheck.swap(target,payload)
                staging = nil
                do {
                    let helper = ScanHelper.destination
                    if (try? ScanHelper.metadata(helper)) != nil {
                        try ScanHelper.sync(host:target,version:item.version,target:helper,firstOpen:false,active:ScanHelper.running)
                    }
                    try restart.run()
                }
                catch { try PackageCheck.swap(target,payload); staging = folder; throw error }
                try? fm.removeItem(at:folder)
                UserDefaults.standard.removeObject(forKey:"releasePending")
                NSApp.terminate(nil)
            } catch { message = error.localizedDescription }
        }
    }
}

struct UpdatesPane:View {
    @ObservedObject var center = UpdateCenter.shared
    @AppStorage("dailyUpdates") var daily = false
    @State private var scanVersion = ""
    @State private var queueStatus = "Checking…"
    @State private var confirm = false
    var body:some View {
        Section {
            HStack(spacing:14) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:58,height:58)
                VStack(alignment:.leading,spacing:4) {
                    Text("SimplePrint").font(.headline)
                    Text("Installed version "+center.version).foregroundStyle(.secondary)
                }
                Spacer()
                if center.busy { ProgressView().controlSize(.small) }
                Button("Check Now") { center.check() }.disabled(center.busy)
            }
            if !center.message.isEmpty { Text(center.message).textSelection(.enabled) }
            if let release = center.release, !center.busy {
                if let notes = release.body, !notes.isEmpty {
                    Text("What’s new in "+release.version).font(.headline)
                    ScrollView { Text(notes).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:154)
                }
                HStack {
                    Link("View on GitHub",destination:URL(string:ReleaseInfo.base+"/tag/"+release.tag_name)!)
                    Spacer()
                    Button("Install & Restart…") { confirm = true }.buttonStyle(.borderedProminent)
                }
            }
            if let date = center.checked { LabeledContent("Last checked",value:date.formatted()) }
        }
        Section {
            Toggle("Check for updates in the background daily",isOn:$daily).toggleStyle(.switch)
                .onChange(of:daily) { _,on in if on { center.check() } }
        } footer: {
            Text("Checks GitHub while SimplePrint is running. Downloads and restarts require confirmation.")
        }
        Section {
            DisclosureGroup("Installed release · "+center.version) {
                Text("Choose USB or network for merged scanners, check both apps for updates, find document edges and export searchable PDFs.")
                Link("View on GitHub",destination:URL(string:ReleaseInfo.base+"/tag/v"+center.version)!)
            }
            LabeledContent("SimpleScan",value:scanVersion)
            LabeledContent("Virtual printer",value:queueStatus)
        }.task {
            queueStatus = await Task.detached { !installed() ? "Not installed" : needsUpdate() ? "Update in General" : "Current" }.value
            while !Task.isCancelled {
                let destination = ScanHelper.destination
                if let info = try? ScanHelper.metadata(destination), let v = info["CFBundleShortVersionString"] as? String {
                    scanVersion = v == center.version ? v : ScanHelper.running ? "Quit SimpleScan to update" : "Open SimpleScan to refresh"
                } else { scanVersion = FileManager.default.fileExists(atPath:destination.path) ? "Separate copy" : "Bundled · "+center.version }
                try? await Task.sleep(nanoseconds:3_000_000_000)
            }
        }
        .alert("Install SimplePrint \(center.release?.version ?? "")?",isPresented:$confirm) {
            Button("Cancel",role:.cancel) {}
            Button("Install & Restart") { center.install() }
        } message: {
            Text("SimplePrint will download the GitHub release, verify its checksum, refresh the managed SimpleScan copy and reopen. Quit SimpleScan first. Old versions are removed after installation. This build is ad-hoc signed and not notarized.")
        }
    }
}

