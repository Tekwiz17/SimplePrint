import Foundation

struct Printer:Identifiable {
    let id:String
    let options:[String:String]
    let standard:Bool
    var name:String {
        let domain = UserDefaults.standard.persistentDomain(forName:"com.tekwiz17.SimplePrint")
        return domain?["alias."+id] as? String ?? originalName
    }
    var originalName:String {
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
import AppKit
extension Printer {
    var icon:NSImage? {
        guard !id.contains("/"),
              let ppd = try? String(contentsOfFile:"/etc/cups/ppd/"+id+".ppd",encoding:.isoLatin1),
              let line = ppd.components(separatedBy:"\n").first(where:{$0.hasPrefix("*APPrinterIconPath:")}),
              let path = line.components(separatedBy:"\"").dropFirst().first,
              path.hasPrefix("/Library/Printers/") || path.hasPrefix("/System/Library/Printers/"),
              !path.contains(".."), path.hasSuffix(".icns") else { return nil }
        return NSImage(contentsOfFile:path)
    }
    var modelKey:String {
        let raw = (options["printer-make-and-model"] ?? "").components(separatedBy:",")[0]
        let value = raw.lowercased().components(separatedBy:CharacterSet.alphanumerics.inverted)
            .filter { !["series","airprint","usb","network","wireless","driver"].contains($0) }.joined()
        return value.contains(where:{$0.isNumber}) ? value : ""
    }
}
