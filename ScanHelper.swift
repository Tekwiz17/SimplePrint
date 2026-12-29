import AppKit
import CoreServices

enum ScanHelper {
    static let identifier = "com.tekwiz17.SimpleScan"
    static let relativePath = "Contents/Helpers/SimpleScan.app"
    static var destination:URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/SimpleScan.app")
    }
    static var running:Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier:identifier).isEmpty
    }
    static func metadata(_ url:URL) throws -> NSDictionary {
        let info = url.appendingPathComponent("Contents/Info.plist")
        guard try url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true,
              let value = NSDictionary(contentsOf:info),
              value["CFBundleIdentifier"] as? String == identifier,
              value["CFBundleExecutable"] as? String == "SimpleScan",
              value["SimplePrintManaged"] as? Bool == true,
              value["LSUIElement"] as? Bool != true,
              value["LSBackgroundOnly"] as? Bool != true,
              FileManager.default.isExecutableFile(atPath:url.appendingPathComponent("Contents/MacOS/SimpleScan").path)
        else { throw Failure("Unexpected SimpleScan app. Check the installation.") }
        return value
    }
    static func verify(_ url:URL, version:String) throws {
        let info = try metadata(url)
        guard info["CFBundleShortVersionString"] as? String == version else {
            throw Failure("SimpleScan and SimplePrint versions don’t match.")
        }
        try run("/usr/bin/codesign",["--verify","--strict",url.path])
    }
    static func register(_ target:URL) throws {
        let status = LSRegisterURL(target as CFURL,true)
        guard status == noErr else {
            throw Failure("macOS couldn’t register SimpleScan (\(status)). Open it in Finder at \(target.path).")
        }
    }
    static func isNewer(_ current:NSDictionary,than incoming:NSDictionary) -> Bool {
        let a = current["CFBundleShortVersionString"] as? String ?? ""
        let b = incoming["CFBundleShortVersionString"] as? String ?? ""
        if a != b { return a.compare(b,options:.numeric) == .orderedDescending }
        return (Int(current["CFBundleVersion"] as? String ?? "") ?? 0) >
               (Int(incoming["CFBundleVersion"] as? String ?? "") ?? 0)
    }
    // Only the user’s first Open action may create a new installation.
    @discardableResult
    static func sync(host:URL, version:String, target:URL, firstOpen:Bool, active:Bool) throws -> Bool {
        let fm = FileManager.default
        let source = host.appendingPathComponent(relativePath)
        let exists = fm.fileExists(atPath:target.path)
        guard exists || firstOpen else { return false }
        let incoming = try metadata(source)
        if exists {
            guard let current = try? metadata(target) else {
                throw Failure("A separate app already exists at \(target.path). Move it aside in Finder and try again.")
            }
            if isNewer(current,than:incoming) {
                if firstOpen { try verify(target,version:current["CFBundleShortVersionString"] as? String ?? "") }
                return false
            }
            if current.isEqual(incoming), !firstOpen || (try? verify(target,version:version)) != nil { return false }
        }
        guard !active else { throw Failure("Save your scans and quit SimpleScan before continuing.") }
        try verify(source,version:version)
        let folder = target.deletingLastPathComponent()
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let staging = folder.appendingPathComponent(".SimplePrint-"+UUID().uuidString)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:staging) }
        let staged = staging.appendingPathComponent("SimpleScan.app")
        try fm.copyItem(at:source,to:staged)
        try verify(staged,version:version)
        if exists { try PackageCheck.swap(target,staged) }
        else { try fm.moveItem(at:staged,to:target) }
        return true
    }

    @MainActor static func refresh(open:Bool) {
        let target = destination
        guard open || FileManager.default.fileExists(atPath:target.path) else { return }
        do {
            if open && FileManager.default.fileExists(atPath:target.path) && (try? metadata(target)) == nil {
                NSWorkspace.shared.activateFileViewerSelecting([target])
                throw Failure("Move the existing SimpleScan out of ~/Applications, then click Open SimpleScan again. Your scans will stay in Pictures.")
            }
            if open && !FileManager.default.fileExists(atPath:target.path) {
                let legacy = URL(fileURLWithPath:"/Applications/SimpleScan.app")
                if FileManager.default.fileExists(atPath:legacy.path) {
                    let alert = NSAlert()
                    alert.messageText = "Another SimpleScan is installed"
                    alert.informativeText = "Keep the old app or move it aside in Finder to avoid duplicate search results. The bundled copy will open from ~/Applications."
                    alert.addButton(withTitle:"Continue")
                    alert.addButton(withTitle:"Show in Finder")
                    if alert.runModal() == .alertSecondButtonReturn {
                        NSWorkspace.shared.activateFileViewerSelecting([legacy])
                        return
                    }
                }
            }
            let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as! String
            let changed = try sync(host:Bundle.main.bundleURL,version:version,target:target,firstOpen:open,active:running)
            if changed || open { try register(target) }
            guard open else { return }
            if let other = NSRunningApplication.runningApplications(withBundleIdentifier:identifier).first,
               other.bundleURL?.standardizedFileURL.path != target.standardizedFileURL.path {
                throw Failure("Quit the separate copy of SimpleScan, then try again.")
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at:target,configuration:config) { _,error in
                if let error { DispatchQueue.main.async { app.alert(error.localizedDescription) } }
            }
        } catch {
            if open { app.alert(error.localizedDescription) }
            else { NSLog("SimpleScan refresh deferred: %@",error.localizedDescription) }
        }
    }

    static func test(host:URL,version:String,root:URL) throws {
        func check(_ ok:Bool,line:Int = #line) {
            if !ok { NSLog("SimpleScan update check failed at line %d",line); exit(1) }
        }
        let sandbox = destination.deletingLastPathComponent().appendingPathComponent("SimplePrint-Test-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:sandbox) }
        let target = sandbox.appendingPathComponent("SimpleScan.app")
        func install(_ open:Bool,_ active:Bool = false) throws -> Bool {
            try sync(host:host,version:version,target:target,firstOpen:open,active:active)
        }
        let skipped = try install(false)
        check(!skipped && !FileManager.default.fileExists(atPath:target.path))
        let created = try install(true)
        let reused = try install(true,true)
        check(created && !reused)
        let moved = root.appendingPathComponent("Moved SimplePrint.app")
        try FileManager.default.moveItem(at:host,to:moved)
        let afterMove = try sync(host:moved,version:version,target:target,firstOpen:true,active:false)
        check(!afterMove)
        try FileManager.default.moveItem(at:moved,to:host)
        let plist = target.appendingPathComponent("Contents/Info.plist")
        let old = NSMutableDictionary(contentsOf:plist)!
        old["CFBundleShortVersionString"] = "999.10.0"
        check(old.write(to:plist,atomically:true))
        let downgrade = try install(false)
        check(!downgrade)
        old["CFBundleShortVersionString"] = "0.4.1"
        check(old.write(to:plist,atomically:true))
        check((try? install(false,true)) == nil)
        let updated = try install(false)
        check(updated)
        try verify(target,version:version)
        try register(target)
        var found = false
        for _ in 0..<40 {
            let urls = NSWorkspace.shared.urlsForApplications(withBundleIdentifier:identifier)
            if urls.contains(where:{ $0.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path }) {
                found = true
                break
            }
            RunLoop.current.run(until:Date().addingTimeInterval(0.1))
        }
        check(found)
        print("Moved host, downgrade protection and Launch Services lookup passed")
        try run(target.appendingPathComponent("Contents/MacOS/SimpleScan").path,["--test"])
        old.removeObject(forKey:"SimplePrintManaged")
        check(old.write(to:plist,atomically:true))
        check((try? install(true)) == nil)
        check(NSDictionary(contentsOf:plist)?["SimplePrintManaged"] == nil)
        print("SimpleScan first launch, reuse, running guard, update, PDF and collision tests passed")
    }
}
