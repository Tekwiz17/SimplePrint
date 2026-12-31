import SwiftUI
import ImageCaptureCore

struct ScanSource:Hashable {
    let title:String
    let address:String
    let method:String
    let paired:Bool

    static func sources(_ printers:[Printer],_ resolved:[String:String],saved:String,method:String) -> [Self] {
        var results = [Self]()
        var hosts = Set<String>()
        func insert(_ title:String,_ address:String,_ mode:String,_ paired:Bool) {
            guard let url = try? ScanLink.address(address,wsd:mode == "WSD").url, let host = url.host?.lowercased(),
                  hosts.insert(host).inserted else { return }
            results.append(Self(title:title,address:address,method:mode,paired:paired))
        }
        // Keep a known working port and resource path ahead of generic Bonjour results.
        if ["WSD","AirScan"].contains(method), let host = (try? ScanLink.address(saved,wsd:method == "WSD"))?.url.host {
            let paired = printers.first { $0.connection == "Network" && URL(string:$0.address)?.host == host.lowercased() }
            let title = resolved.keys.sorted().first { URL(string:resolved[$0] ?? "")?.host == host }
            insert(paired?.name ?? title ?? host,saved,method,paired != nil)
        }
        for (title,address) in resolved.sorted(by:{$0.key < $1.key}) {
            let match = printers.filter { $0.connection == "Network" && Studio.matches($0,title) }
            insert(match.count == 1 ? match[0].name : title,address,"Auto",match.count == 1)
        }
        for printer in printers where printer.connection == "Network" {
            guard let host = URL(string:printer.address)?.host, ScanLink.local(host) else { continue }
            let savedHost = (try? ScanLink.address(saved,wsd:false))?.url.host
            if savedHost == host && ["WSD","AirScan"].contains(method) { insert(printer.name,saved,method,true) }
            else { insert(printer.name,host,"Auto",true) }
        }
        if !saved.isEmpty { insert((try? ScanLink.address(saved,wsd:false))?.url.host ?? saved,saved,method,false) }
        return results
    }
    func check() async -> ScanProfile? {
        if method != "WSD", let link = try? ScanLink.address(address,wsd:false),
           let p = try? await link.inspect() { return p }
        guard !Task.isCancelled, method != "AirScan",
              let host = (try? ScanLink.address(address,wsd:false))?.url.host,
              let link = try? ScanLink.address(method == "WSD" ? address : host,wsd:true) else { return nil }
        if link.url.path == "/", let found = try? await link.resolveWSD() { return found }
        guard !Task.isCancelled else { return nil }
        return try? await link.inspect()
    }
}

struct ScannerChoice:Identifiable {
    enum Route {
        case native(ICScannerDevice)
        case direct(ScanProfile)
        case vendor(VendorScan)
    }
    let id:String
    let title:String
    let detail:String
    let route:Route
    static func automatic(_ ids:[String],saved:String,enabled:Bool) -> String? {
        guard enabled else { return nil }
        if ids.contains(saved) { return saved }
        return saved.isEmpty && ids.count == 1 ? ids.first : nil
    }
}

@MainActor final class ScannerList:ObservableObject {
    @Published var verified = [ScanSource:ScanProfile]()
    @Published var probing = false
    @Published var revision = 0
    private var epoch = 0
    func refresh() { verified.removeAll(); revision += 1 }
    func probe(_ sources:[ScanSource]) async {
        epoch += 1
        let current = epoch
        verified = verified.filter { sources.contains($0.key) }
        let missing = sources.filter { verified[$0] == nil }
        probing = !missing.isEmpty
        defer { if epoch == current { probing = false } }
        await withTaskGroup(of:(ScanSource,ScanProfile?).self) { group in
            var it = missing.makeIterator()
            for _ in 0..<4 {
                if let item = it.next() { group.addTask { (item,await item.check()) } }
            }
            for await (source,profile) in group {
                guard !Task.isCancelled, epoch == current else { group.cancelAll(); return }
                if let profile { verified[source] = profile }
                if let item = it.next() { group.addTask { (item,await item.check()) } }
            }
        }
    }
    func choices(_ model:Studio,_ direct:DirectScanner) -> [ScannerChoice] {
        var output = [ScannerChoice]()
        var hosts = Set<String>()
        for (source,profile) in verified.sorted(by:{$0.key.title < $1.key.title}) {
            let host = profile.link.url.host ?? source.address
            hosts.insert(host.lowercased())
            let detail = (source.paired ? "SimplePrint · " : "")+profile.link.kind+" · "+host
            output.append(ScannerChoice(id:profile.link.id,title:source.title,detail:detail,route:.direct(profile)))
        }
        for vendor in direct.matches {
            if !vendor.host.isEmpty && !hosts.insert(vendor.host.lowercased()).inserted { continue }
            let matches = model.queues.filter { p in
                guard p.connection == "Network" else { return false }
                if let host = URL(string:p.address)?.host, ScanLink.local(host) { return host == vendor.host }
                return Studio.matches(p,vendor.name)
            }
            let paired = matches.count == 1
            let detail = (paired ? "SimplePrint · " : "")+vendor.family+" · "+(vendor.host.isEmpty ? "Network" : vendor.host)
            output.append(ScannerChoice(id:vendor.id,title:paired ? matches[0].name : vendor.name,detail:detail,route:.vendor(vendor)))
        }
        for scanner in model.devices {
            let name = model.label(scanner).replacingOccurrences(of:" · SimplePrint",with:"").replacingOccurrences(of:" · USB",with:"")
            let uid = scanner.uuidString ?? String(describing:ObjectIdentifier(scanner))
            let usb = String(describing:scanner.transportType).lowercased().contains("usb")
            output.append(ScannerChoice(id:"native:"+uid,title:name,detail:usb ? "USB · macOS" : (model.label(scanner).hasSuffix(" · SimplePrint") ? "SimplePrint · macOS" : "macOS"),route:.native(scanner)))
        }
        // A manual setup may link a Bonjour queue to a vendor-specific ID
        // whose advertised name and host both differ from the CUPS queue.
        return output.map { item in
            let known = model.queues.filter { UserDefaults.standard.string(forKey:$0.setupKey) == item.id }
            guard known.count == 1 else { return item }
            return ScannerChoice(id:item.id,title:known[0].name,detail:item.detail,route:item.route)
        }
    }
}

extension Printer {
    var setupKey:String { "configured."+id+"."+modelKey+"."+connection }
    var wasSetUp:Bool { UserDefaults.standard.string(forKey:setupKey)?.isEmpty == false }
    func markSetup(_ id:String) {
        if !id.isEmpty { UserDefaults.standard.set(id,forKey:setupKey) }
    }
}

extension ScannerChoice {
    static func pairs(_ queues:[Printer]) -> [[Printer]] {
        let prefs = UserDefaults.standard.persistentDomain(forName:"com.tekwiz17.SimplePrint") ?? [:]
        return queues.compactMap { p in
            guard p.connection == "Network", let record = prefs["mergedRoute."+p.id] as? [String:String],
                  record["model"] == p.modelKey,
                  let usb = queues.first(where:{$0.id == record["id"] && $0.connection == "USB" && $0.modelKey == p.modelKey}) else { return nil }
            return [p,usb]
        }
    }
    func matchesQueue(_ p:Printer) -> Bool {
        if UserDefaults.standard.string(forKey:p.setupKey) == id { return true }
        let host:String?
        switch route {
        case .native(let device):
            let usb = String(describing:device.transportType).lowercased().contains("usb")
            return usb == (p.connection == "USB") && Studio.matches(p,device.name ?? title)
        case .direct(let profile): host = profile.link.url.host
        case .vendor(let device): host = device.host
        }
        guard p.connection == "Network" else { return false }
        if let address = URL(string:p.address)?.host, ScanLink.local(address), let host, !host.isEmpty {
            return address == host || (p.name == title && detail.hasPrefix("SimplePrint"))
        }
        return Studio.matches(p,title)
    }
}

