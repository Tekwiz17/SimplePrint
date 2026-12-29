import SwiftUI
import Foundation

struct Candidate:Identifiable {
    let name:String
    let address:String
    var evidence:[String] = []
    var model:DriverRecord? { DriverRecord.identify(evidence + [name]) }
    var id:String { address }
    var usb:Bool { address.hasPrefix("usb:") }
    static func endpoint(_ input:String) -> String? {
        let raw = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.contains(where:{$0.isWhitespace}),
              var parts = URLComponents(string:raw.contains("://") ? raw : "ipp://"+raw),
              ["ipp","ipps"].contains(parts.scheme ?? ""),
              let host = parts.host, !host.isEmpty, 
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port != 49371, (1...65535).contains(parts.port ?? 631),
              !["localhost","::1","0.0.0.0"].contains(host.lowercased()), !host.hasPrefix("127.") else { return nil }
        if parts.path.isEmpty || parts.path == "/" { parts.path = "/ipp/print" }
        return parts.url?.absoluteString
    }
    static func wired(_ output:String) -> [Candidate] {
        output.split(separator:"\n").compactMap { line in
            let fields = line.split(separator:" ")
            guard fields.count == 2, fields[0] == "direct", fields[1].hasPrefix("usb://"),
                  let url = URLComponents(string:String(fields[1])), let brand = url.host else { return nil }
            return Candidate(name:brand+" "+url.path.trimmingCharacters(in:CharacterSet(charactersIn:"/")),address:String(fields[1]))
        }
    }
}

final class Search: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published var devices = [Candidate]()
    @Published var message = ""
    private var browsers = [NetServiceBrowser]()
    private var services = [NetService]()
    private var addresses = [ObjectIdentifier:String]()
    func start() {
        stop()
        devices = []
        message = ""
        for type in ["_ipps._tcp.","_ipp._tcp."] {
            let browser = NetServiceBrowser()
            browsers.append(browser)
            browser.delegate = self
            browser.searchForServices(ofType:type,inDomain:"local.")
        }
    }
    func stop() {
        for browser in browsers { browser.delegate = nil; browser.stop() }
        for service in services { service.delegate = nil; service.stop() }
        services = []; browsers = []; addresses = [:]
    }
    func netServiceBrowser(_ browser:NetServiceBrowser,didNotSearch errorDict:[String:NSNumber]) {
        message = "Network discovery unavailable. Check Local Network access or enter a printer address."
    }
    func netServiceBrowser(_ browser:NetServiceBrowser,didFind service:NetService,moreComing:Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout:6)
    }
    func netServiceBrowser(_ browser:NetServiceBrowser,didRemove service:NetService,moreComing:Bool) {
        for old in services.filter({$0.name == service.name && $0.type == service.type}) {
            old.delegate = nil
            old.stop()
            if let url = addresses.removeValue(forKey:ObjectIdentifier(old)) { devices.removeAll{$0.address == url} }
            services.removeAll{$0 === old}
        }
    }
    func netServiceDidResolveAddress(_ service:NetService) {
        guard let host = service.hostName, service.port > 0 else { return }
        let attrs = NetService.dictionary(fromTXTRecord:service.txtRecordData() ?? Data())
        let resource = attrs["rp"].flatMap { String(data:$0,encoding:.utf8) } ?? "ipp/print"
        var parts = URLComponents()
        parts.scheme = service.type.hasPrefix("_ipps.") ? "ipps" : "ipp"
        parts.host = host.trimmingCharacters(in:CharacterSet(charactersIn:"."))
        parts.port = service.port
        parts.path = "/" + resource.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        guard let url = Candidate.endpoint(parts.string ?? ""), !devices.contains(where:{$0.id == url}) else { return }
        addresses[ObjectIdentifier(service)] = url
        func field(_ key:String) -> String {
            guard let bytes = attrs.first(where:{ $0.key.lowercased() == key })?.value else { return "" }
            return String(decoding:bytes,as:UTF8.self)
        }
        let evidence = [field("ty"),field("product"),field("usb_mfg")+" "+field("usb_mdl")]
        devices.append(Candidate(name:service.name,address:url,evidence:evidence))
    }
}

struct Wizard: View {
    let refreshID:UUID
    let installedDevices:[Printer]
    let system:()->Void
    let findDriver:(DriverRecord?)->Void
    let finish:()->Void
    @StateObject private var search = Search()
    @State private var address = ""
    @State private var label = ""
    @State private var wired = [Candidate]()
    @State private var waiting = true
    @State private var local = [String:[String]]()
    @State private var chosen = ""
    @State private var discovered:Candidate?
    @State private var installedRows = [String]()
    @State private var choosingModel = false
    @ObservedObject private var custom = CustomLibrary.shared
    private var imported:LocalPPD? { custom.items.first { $0.key == chosen } }
    private var validSelection:Bool {
        chosen.isEmpty ? usb == nil : imported != nil || installedRows.contains(chosen)
    }
    private var driverLabel:String {
        if let imported { return imported.name }
        if chosen.isEmpty { return usb == nil ? "Automatic · IPP Everywhere" : "Choose a driver" }
        return String(chosen.split(separator:" ",maxSplits:1).last ?? "")
    }
    var options:[String] { guard let device = usb ?? discovered, let match = device.model else { return [] }; return local[match.id] ?? [] }
    @State private var usb:Candidate?
    @State private var usbError = false
    @State private var confirm = false
    @State private var busy = false
    @State private var issue = ""
    var endpoint:String? { usb?.address ?? Candidate.endpoint(address) }
    var title:String { label.trimmingCharacters(in:.whitespacesAndNewlines) }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Section("Nearby printers") {
                ForEach((wired + search.devices).sorted{$0.name < $1.name}) { item in
                    HStack {
                        Image(systemName:item.usb ? "cable.connector" : "network").foregroundStyle(Color.accentColor)
                        VStack(alignment:.leading) {
                            Text(item.name).fontWeight(.medium)
                            if let record = item.model, record.id != item.name { Text(record.id).font(.caption) }
                            Text(item.usb ? "USB" : item.address).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        if installedDevices.contains(where:{$0.address == item.address.lowercased()}) {
                            Text("Installed").foregroundStyle(.secondary)
                        } else if item.usb {
                            Button("Select") {
                                let matches = item.model.flatMap { local[$0.id] } ?? []
                                chosen = matches.count == 1 ? matches[0] : ""
                                discovered = nil; usb = item; label = item.name; issue = ""
                            }
                        } else {
                            Button("Select") { usb = nil; chosen = ""; discovered = item; address = item.address; label = item.name; issue = "" }
                        }
                    }
                }
                if waiting { ProgressView("Looking for printers…").controlSize(.small) }
                else if wired.isEmpty && search.devices.isEmpty { Text("No printers found. Try an address below or refresh.").foregroundStyle(.secondary) }
                if usbError { Text("USB discovery unavailable. Use Printers & Scanners to check USB devices.").font(.caption) }
                if !search.message.isEmpty { Text(search.message).font(.caption) }
            }
            Section {
                if let usb {
                    LabeledContent("USB",value:usb.name)
                    Button("Use network instead") { self.usb = nil; label = ""; chosen = "" }
                } else { TextField("Address",text:$address,prompt:Text("192.168.1.20 or ipp://…")) }
                TextField("Printer name",text:$label,prompt:Text("Office Printer"))
                LabeledContent("Driver") {
                    Menu(driverLabel) {
                        if usb == nil { Button("Automatic · IPP Everywhere") { chosen = "" } }
                        if !options.isEmpty {
                            Section("Matching drivers") {
                                ForEach(options,id:\.self) { row in
                                    Button(String(row.split(separator:" ",maxSplits:1).last ?? "")) { chosen = row }
                                }
                            }
                        }
                        Button("Choose Installed Model…") { choosingModel = true }
                        if !custom.items.isEmpty {
                            Section("Custom drivers") {
                                ForEach(custom.items) { item in Button(item.name) { chosen = item.key } }
                            }
                        }
                    }.disabled(waiting)
                }
                if chosen.isEmpty && usb != nil { Text("USB needs an installed driver or a custom PPD.").foregroundStyle(.secondary) }
                Button("Find Driver…") { findDriver((usb ?? discovered)?.model) }
                if let endpoint { Text(endpoint).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                else if !address.isEmpty { Text("Enter a hostname, IP address or IPP URL.").foregroundStyle(.orange) }
                if !issue.isEmpty { Text(issue).foregroundStyle(.red).textSelection(.enabled) }
                Button(busy ? "Adding…" : "Add to This Mac…") { confirm = true }
                    .buttonStyle(.borderedProminent).disabled(!validSelection || endpoint == nil || title.isEmpty || title.count > 100)
            } header: { Text(usb == nil ? "Network printer" : "USB printer") } footer: {
                Text(imported != nil ? "Uses your imported printer description." : chosen.isEmpty ? "Network printers use IPP Everywhere by default." : "Confirm the driver matches your printer model.")
            }
            Button("Open Printers & Scanners",action:system)
        }.disabled(busy)
        .sheet(isPresented:$choosingModel) { ModelChooser(chosen:$chosen,rows:installedRows) }
        .onChange(of:address) { _,new in
            if usb == nil && discovered?.address != new { chosen = ""; discovered = nil }
        }
        .task(id:refreshID) {
            search.start()
            waiting = true
            usbError = false
            wired = []
            let result = await Task.detached { try? run("/usr/sbin/lpinfo",["--timeout","4","--include-schemes","usb","-v"]) }.value
            let models = await Task.detached { (try? run("/usr/sbin/lpinfo",["-m"])) ?? "" }.value
            guard !Task.isCancelled else { return }
            installedRows = models.components(separatedBy:.newlines).filter { $0.contains(" ") && !$0.hasPrefix("everywhere ") }
            local = await Task.detached { DriverRecord.index(models) }.value
            wired = Candidate.wired(result ?? "")
            usbError = result == nil
            waiting = false
        }.onDisappear { search.stop() }
        .alert("Add printer to macOS?",isPresented:$confirm) {
            Button("Cancel",role:.cancel) {}
            Button("Add Printer",action:add)
        } message: { Text("\(title)\n\(endpoint ?? "")\n\(driverLabel)\nAvailable to all apps. macOS may request administrator approval.") }
    }
    func add() {
        guard let url = endpoint else { return }
        let selected = usb
        let requested = chosen
        let ppd = imported
        let display = title
        issue = ""
        app.setupTasks += 1
        busy = true
        DispatchQueue.global(qos:.userInitiated).async {
            defer { DispatchQueue.main.async { app.setupTasks -= 1 } }
            do {
                let existing = printers()
                guard !existing.contains(where:{$0.address == url.lowercased() || $0.name.caseInsensitiveCompare(display) == .orderedSame}),
                      display.lowercased() != "simpleprint" else { throw Failure("This address or name is already in use.") }
                if selected != nil {
                    let connected = try run("/usr/sbin/lpinfo",["--timeout","4","--include-schemes","usb","-v"])
                    guard Candidate.wired(connected).contains(where:{$0.address == url}) else { throw Failure("Printer disconnected. Reconnect and refresh.") }
                }
                var driver = "everywhere"
                if ppd == nil && (!requested.isEmpty || selected != nil) {
                    let models = try run("/usr/sbin/lpinfo",["-m"]).components(separatedBy:.newlines)
                    guard models.contains(requested), let code = requested.split(separator:" ").first, !code.hasPrefix("-") else { throw Failure("Choose an installed printer driver again.") }
                    driver = String(code)
                }
                let id = (selected == nil ? "IPP_" : "USB_") + String(UUID().uuidString.prefix(12))
                let args = ["-p",id,"-E","-v",url,"-D",display,"-o","printer-is-shared=false"]
                if let ppd { try ppd.withFile { path in try administer(args+["-P",path]) } }
                else { try administer(args+["-m",driver]) }
                guard printers().contains(where:{$0.id == id}) else { throw Failure("Check Printers & Scanners to confirm installation.") }
                DispatchQueue.main.async { busy = false; finish() }
            } catch {
                DispatchQueue.main.async { busy = false; issue = error.localizedDescription }
            }
        }
    }
}
