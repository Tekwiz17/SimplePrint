import Foundation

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