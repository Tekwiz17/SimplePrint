import Foundation

// Separate unprivileged process, no shell, no system-wide SANE configuration.
struct VendorScan:Identifiable,Equatable {
    let device:String
    let name:String
    let host:String
    var id:String { device+"@"+host }
    var family:String { device.hasPrefix("xerox_mfp:") ? "Xerox MFP" : device.hasPrefix("pixma:") ? "Canon" : "Epson" }
    static func config(_ host:String,discovery:Bool) -> [String:String] {
        let epson = discovery ? "net autodiscovery" : "net "+host
        let canon = discovery ? "" : "auto_detection=no\nbjnp://"+host+"\nmfnp://"+host
        return ["dll":"epsonds\nepson2\npixma\nxerox_mfp","xerox_mfp":discovery ? "" : "tcp "+host,"epsonds":epson,"epson2":epson,"pixma":canon]
    }
    static func execute(_ args:[String],host:String,discovery:Bool = false,seconds:Double = 18) async throws -> Data {
        guard discovery || ScanLink.local(host) else { throw ScanIssue("Enter a local printer address.") }
        guard host.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 46 }) else { throw ScanIssue("Invalid printer address.") }
        try Task.checkCancellation()
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:dir) }
        for (name,config) in Self.config(host,discovery:discovery) {
            try (config+"\n").write(to:dir.appendingPathComponent(name+".conf"),atomically:true,encoding:.utf8)
        }
        let output = dir.appendingPathComponent("output")
        let errors = dir.appendingPathComponent("errors")
        try Data().write(to:output)
        try Data().write(to:errors)
        let file = try FileHandle(forWritingTo:output)
        let log = try FileHandle(forWritingTo:errors)
        let p = Process()
        p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/scanimage")
        p.currentDirectoryURL = dir
        p.environment = ["SANE_CONFIG_DIR":dir.path,"HOME":dir.path,"TMPDIR":dir.path,"LC_ALL":"C","PATH":"/usr/bin:/bin"]
        p.arguments = args
        p.standardOutput = file
        p.standardError = log
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let end = Date().addingTimeInterval(seconds)
        while p.isRunning && Date() < end && !Task.isCancelled {
            try? await Task.sleep(nanoseconds:120_000_000)
        }
        if p.isRunning {
            p.terminate()
            for _ in 0..<10 where p.isRunning { usleep(50_000) }
            if p.isRunning { kill(p.processIdentifier,SIGKILL) }
            p.waitUntilExit()
            try Task.checkCancellation()
            throw ScanIssue("Scanner timed out. Wake it and close other scanning apps.")
        }
        try file.close()
        try log.close()
        try Task.checkCancellation()
        guard p.terminationStatus == 0 else {
            let detail = (try? String(contentsOf:errors,encoding:.utf8)) ?? ""
            if detail.localizedCaseInsensitiveContains("busy") { throw ScanIssue("Scanner busy. Close other scanning apps and retry.") }
            throw ScanIssue("The scanner didn’t accept the request. Check its address or try another method.")
        }
        return try Data(contentsOf:output)
    }
    static func parse(_ text:String,host:String) -> [VendorScan] {
        var seen = Set<String>()
        return text.components(separatedBy:.newlines).compactMap { row in
            let parts = row.components(separatedBy:"|")
            guard parts.count == 3 else { return nil }
            let token = parts[0]
            guard token.rangeOfCharacter(from:.controlCharacters) == nil, seen.insert(token).inserted else { return nil }
            var address = host
            if token.hasPrefix("epsonds:net:") || token.hasPrefix("epson2:net:") {
                address = String(token.split(separator:":").last ?? "")
                guard ScanLink.local(address) else { return nil }
            } else if token.hasPrefix("xerox_mfp:") { guard ScanLink.local(host) else { return nil } } else if !token.hasPrefix("pixma:") { return nil }
            return VendorScan(device:token,name:(parts[1]+" "+parts[2]).trimmingCharacters(in:.whitespaces),host:address)
        }
    }
    static func discover(_ host:String = "") async throws -> [VendorScan] {
        let bytes = try await execute(["-f","%d|%v|%m%n"],host:host,discovery:host.isEmpty,seconds:24)
        return parse(String(decoding:bytes,as:UTF8.self),host:host)
    }
    func options() async throws -> String {
        let result = try await Self.execute(["-d",device,"-A"],host:host,discovery:host.isEmpty,seconds:16)
        return String(decoding:result,as:UTF8.self)
    }
    func image(dpi:Int,color:String) async throws -> Data {
        var args = ["-d",device,"--format=tiff"]
        if dpi > 0 { args += ["--resolution",String(dpi)] }
        if color != "Default" { args += ["--mode",color == "RGB24" ? "Color" : "Gray"] }
        return try await Self.execute(args,host:host,discovery:host.isEmpty,seconds:125)
    }
    static func test() async throws {
        let list = parse("epsonds:net:192.168.1.20|Epson|ET Series\npixma:abc|Canon|TS Series\ntest:0|Other|Test",host:"")
        precondition(list.count == 2 && list[0].family == "Epson" && list[1].family == "Canon")
        let args = ["-d","test:0","--format=tiff","--resolution","75","--mode","Color","-x","20","-y","20"]
        let data = try await execute(args,host:"192.168.1.20")
        precondition(data.count > 500 && (data.starts(with:[73,73]) || data.starts(with:[77,77])))
        print("Bundled scanner process and virtual TIFF capture passed")
    }
}
