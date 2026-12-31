import IOKit
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Network
import ServiceManagement

let legacyURI = "socket://127.0.0.1:49371/?waiteof=false"
let uri = legacyURI + "&snmp=false"

enum VirtualQueue {
    case legacy, optimized, unmanaged

    init(_ report:String) {
        // lpstat's prefix is localized. Match the entire device URI, never a substring.
        let fields = report.split(whereSeparator:{ $0.isWhitespace })
        switch fields.last.map(String.init) ?? "" {
        case legacyURI: self = .legacy
        case uri, "socket://127.0.0.1:49371/?snmp=false&waiteof=false": self = .optimized
        default: self = .unmanaged
        }
    }
    static func read() -> Self {
        Self((try? run("/usr/bin/lpstat",["-v","SimplePrint"])) ?? "")
    }
    func changes(definitionPath:String?) -> [String]? {
        guard self != .unmanaged, self == .legacy || definitionPath != nil else { return nil }
        var args = ["-p","SimplePrint","-v",uri]
        if let path = definitionPath { args += ["-P",path] }
        return args
    }
}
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
        levels.compactMap { supply in
            supply.value.map { "\(supply.label) \($0)%" }
        }.joined(separator:" · ")
    }
    var status:String {
        if options["simpleprint-usb"] == "missing" { return "Offline" }
        let reasons = options["printer-state-reasons"] ?? ""
        if ["offline","not-connected","printer-unreachable","connecting-to-device","shutdown"].contains(where:{ reasons.contains($0) }) { return "Offline" }
        if reasons.contains("media-jam") { return "Paper jam" }
        if reasons.contains("cover-open") { return "Cover open" }
        if reasons.contains("marker-supply-empty") || reasons.contains("toner-empty") { return "Replace ink or toner" }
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
    VirtualQueue.read() != .unmanaged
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
func definitionChanged() -> Bool {
    guard let data = definition() else { return false }
    return UserDefaults.standard.data(forKey:"installedDefinition") != data
}
func needsUpdate() -> Bool {
    VirtualQueue.read() == .legacy || definitionChanged()
}
func updateQueue(allowPrompt:Bool) throws {
    let path = definitionChanged() ? Bundle.main.path(forResource:"SimplePrint",ofType:"ppd") : nil
    guard let args = VirtualQueue.read().changes(definitionPath:path) else { return }
    do { try run("/usr/sbin/lpadmin",args) }
    catch {
        guard allowPrompt, VirtualQueue.read().changes(definitionPath:path) == args else { throw error }
        try administer(args)
    }
    guard VirtualQueue.read() == .optimized else {
        throw Failure("Couldn’t verify the virtual printer update. Refresh Diagnostics and try again.")
    }
    if path != nil { UserDefaults.standard.set(definition(),forKey:"installedDefinition") }
}

struct PrinterSnapshot {
    let devices = livePrinters()
    let queue = VirtualQueue.read()
    var active:Bool { queue != .unmanaged }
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
            serials.insert(value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased())
        }
    }
    return queues.map { p in
        guard p.connection == "USB",
              let serial = URLComponents(string:p.address)?.queryItems?.first(where:{$0.name == "serial"})?.value?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(),
              serial.count >= 5, Set(serial).count > 1, serial != "unknown", !serials.contains(serial) else { return p }
        var options = p.options
        options["simpleprint-usb"] = "missing"
        return Printer(id:p.id,options:options,standard:p.standard)
    }
}
