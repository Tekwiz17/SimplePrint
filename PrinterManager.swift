import IOKit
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
extension Printer {
    var available:Bool {
        !offline && guidance == nil && !paused && !rejecting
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
        if options["simpleprint-usb"] == "missing" { return "Offline" }
        let reasons = options["printer-state-reasons"] ?? ""
        if ["offline","not-connected","printer-unreachable","connecting-to-device","shutdown"].contains(where:{ reasons.contains($0) }) { return "Offline" }
        if reasons.contains("media-jam") { return "Paper jam" }
        if reasons.contains("cover-open") { return "Cover open" }
        if reasons.contains("marker-supply-empty") { return "Replace ink or toner" }
        if reasons.contains("media-empty") { return "Out of paper" }
        if rejecting { return "Jobs paused" }
        if paused { return "Paused" }
        if reasons.contains("marker-supply-low") || reasons.contains("toner-low") { return "Low ink or toner" }
        switch options["printer-state"] {
        case "3": return "Idle"
        case "4": return "Printing"
        case "5": return "Paused"
        default: return ""
        }
    }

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
    let devices = livePrinters()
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

func livePrinters() -> [Printer] {
    let queues = printers()
    guard queues.contains(where:{$0.connection == "USB"}) else { return queues }
    var iterator:io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOUSBHostDevice"),&iterator) == KERN_SUCCESS else { return queues }
    defer { IOObjectRelease(iterator) }
    var serials = Set<String>()
    while true {
        let device = IOIteratorNext(iterator)
        if device == 0 { break }
        defer { IOObjectRelease(device) }
        if let value = IORegistryEntryCreateCFProperty(device,"USB Serial Number" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? String {
            serials.insert(value.lowercased())
        }
    }
    return queues.map { p in
        guard p.connection == "USB",
              let serial = URLComponents(string:p.address)?.queryItems?.first(where:{$0.name == "serial"})?.value,
              serial.count >= 5, Set(serial).count > 1, serial != "unknown", !serials.contains(serial) else { return p }
        var options = p.options
        options["simpleprint-usb"] = "missing"
        return Printer(id:p.id,options:options,standard:p.standard)
    }
}
