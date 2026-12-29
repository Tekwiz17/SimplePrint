import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Network
import ServiceManagement

let uri = "socket://127.0.0.1:49371/?waiteof=false"
struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ m: String) { message = m }
}
@discardableResult func run(_ path: String, _ args: [String]) throws -> String {
    let p = Process(), output = Pipe()
    p.executableURL = URL(fileURLWithPath:path)
    p.arguments = args
    p.standardOutput = output
    p.standardError = output
    try p.run()
    let result = String(decoding:output.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
    p.waitUntilExit()
    if p.terminationStatus != 0 { throw Failure(result) }
    return result
}
struct Printer:Identifiable {
    let id:String
    let options:[String:String]
    let standard:Bool
    var name:String {
        let label = options["printer-info"] ?? ""
        return label.isEmpty ? id.replacingOccurrences(of:"_",with:" ") : label
    }
    var address:String { (options["device-uri"] ?? "").lowercased() }
    var virtual:Bool {
        id.lowercased() == "simpleprint" || address.contains("127.0.0.1:49371") || address.contains("localhost:49371")
    }
    var connection:String {
        switch address.components(separatedBy:":").first ?? "" {
        case "usb","usbprint": return "USB"
        case "dnssd","ipp","ipps","lpd","socket","smb","mdns": return "Network"
        default: return ""
        }
    }
    var available:Bool {
        !["Offline","Paused","Jobs paused"].contains(status) && options["printer-state"] != "5"
    }
    var supplies:String {
        let names = (options["marker-names"] ?? "").components(separatedBy:",")
        return (options["marker-levels"] ?? "").split(separator:",").enumerated().compactMap { index, value -> String? in
            guard let level = Int(value), (0...100).contains(level) else { return nil }
            let title = index < names.count && !names[index].isEmpty ? names[index] : "Supply \(index+1)"
            return "\(title) \(level)%"
        }.joined(separator:" · ")
    }
    var status:String {
        let reasons = options["printer-state-reasons"] ?? ""
        if ["offline","not-connected","printer-unreachable","connecting-to-device","shutdown"].contains(where:{ reasons.contains($0) }) { return "Offline" }
        if options["printer-is-accepting-jobs"] == "false" { return "Jobs paused" }
        if reasons.contains("media-jam") { return "Paper jam" }
        if reasons.contains("cover-open") { return "Cover open" }
        if reasons.contains("marker-supply-empty") { return "Replace ink or toner" }
        if reasons.contains("media-empty") { return "Out of paper" }
        if reasons.contains("marker-supply-low") || reasons.contains("toner-low") { return "Low ink or toner" }
        switch options["printer-state"] {
        case "3": return "Idle"
        case "4": return "Printing"
        case "5": return "Paused"
        default: return ""
        }
    }
    var icon:NSImage? {
        guard !id.contains("/"),
              let ppd = try? String(contentsOfFile:"/etc/cups/ppd/"+id+".ppd",encoding:.isoLatin1),
              let line = ppd.components(separatedBy:"\n").first(where:{$0.hasPrefix("*APPrinterIconPath:")}),
              let path = line.components(separatedBy:"\"").dropFirst().first,
              path.hasPrefix("/Library/Printers/") || path.hasPrefix("/System/Library/Printers/"),
              !path.contains(".."), path.hasSuffix(".icns") else { return nil }
        return NSImage(contentsOfFile:path)
    }
}
func printers() -> [Printer] {
    var list:UnsafeMutablePointer<cups_dest_t>?
    let n = cupsGetDests(&list)
    guard let list else { return [] }
    defer { cupsFreeDests(n,list) }
    var devices = [Printer]()
    for i in 0..<Int(n) {
        let d = list[i]
        guard d.instance == nil else { continue }
        var options = [String:String]()
        for j in 0..<Int(d.num_options) {
            let item = d.options[j]
            options[String(cString:item.name)] = String(cString:item.value)
        }
        let device = Printer(id:String(cString:d.name),options:options,standard:d.is_default != 0)
        if !device.virtual { devices.append(device) }
    }
    return devices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}
func installed() -> Bool {
    ((try? run("/usr/bin/lpstat",["-v","SimplePrint"])) ?? "").contains(uri)
}
func administer(_ args:[String]) throws {
            let command = (["/usr/sbin/lpadmin"]+args).map { "'" + $0.replacingOccurrences(of:"'",with:"'\\''") + "'" }.joined(separator:" ")
            let script = "on run argv\n do shell script (item 1 of argv) with administrator privileges\nend run"
            try run("/usr/bin/osascript",["-e",script,command])
}
func definition() -> Data? {
    guard let url = Bundle.main.url(forResource:"SimplePrint",withExtension:"ppd") else { return nil }
    return try? Data(contentsOf:url)
}
func needsUpdate() -> Bool {
    guard let data = definition() else { return false }
    return UserDefaults.standard.data(forKey:"installedDefinition") != data
}
func updateQueue(allowPrompt:Bool) throws {
    guard needsUpdate(), installed(), let path = Bundle.main.path(forResource:"SimplePrint",ofType:"ppd") else { return }
    let args = ["-p","SimplePrint","-P",path]
    do { try run("/usr/sbin/lpadmin",args) }
    catch {
        guard allowPrompt, installed() else { throw error }
        try administer(args)
    }
    if installed() { UserDefaults.standard.set(definition(),forKey:"installedDefinition") }
}

struct PrinterSnapshot {
    let devices = printers()
    let active = installed()
    let jobs:[String:Int]
    init() {
        var totals = [String:Int]()
        if let result = try? run("/usr/bin/lpstat",["-o"]) {
            for device in devices { totals[device.id] = 0 }
            for line in result.split(separator:"\n") {
                guard let job = line.split(separator:" ").first, let dash = job.lastIndex(of:"-") else { continue }
                totals[String(job[..<dash]),default:0] += 1
            }
        }
        jobs = totals
    }
}
