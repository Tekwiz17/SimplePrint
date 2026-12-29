import SwiftUI
import Network

extension Printer {
    var paused:Bool { options["printer-state"] == "5" }
    var rejecting:Bool { options["printer-is-accepting-jobs"] == "false" }
    var queueState:String {
        if paused && rejecting { return "Paused · not accepting jobs" }
        if paused { return "Paused" }
        if rejecting { return "Not accepting jobs" }
        return options["printer-state"] == nil ? "Unknown" : "Enabled"
    }
    var rawAddress:String { options["device-uri"] ?? "" }
    var repairable:Bool {
        !virtual && !rawAddress.isEmpty && (paused || rejecting) &&
        !["Paper jam","Out of paper","Cover open","Replace ink or toner"].contains(status)
    }
    func enableQueue() throws {
        guard repairable, printers().contains(where:{ $0.id == id && $0.rawAddress == rawAddress && $0.repairable }) else {
            throw Failure("Printer changed. Refresh before trying again.")
        }
        try administer(["-p",id,"-E"])
        guard let updated = printers().first(where:{ $0.id == id && $0.rawAddress == rawAddress }),
              !updated.paused && !updated.rejecting else {
            throw Failure("The queue is still unavailable. Check the printer display and try again.")
        }
    }
}

enum ConnectionTest {
    static func endpoint(_ raw:String) -> NWEndpoint? {
        guard let parts = URLComponents(string:raw), let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        if scheme == "dnssd" || scheme == "mdns" {
            for type in ["_ipps._tcp","_ipp._tcp","_printer._tcp","_pdl-datastream._tcp"] {
                guard let range = host.range(of:"."+type+".",options:[.caseInsensitive,.backwards]) else { continue }
                let domain = String(host[range.upperBound...])
                let service = String(host[..<range.lowerBound])
                guard !service.isEmpty, ["local","local."].contains(domain.lowercased()) else { return nil }
                return .service(name:service,type:type,domain:"local.",interface:nil)
            }
            return nil
        }
        guard let fallback = ["ipp":631,"ipps":631,"socket":9100,"lpd":515][scheme],
              let number = UInt16(exactly:parts.port ?? fallback), number > 0, number != 49371,
              let port = NWEndpoint.Port(rawValue:number) else { return nil }
        return .hostPort(host:NWEndpoint.Host(host.trimmingCharacters(in:CharacterSet(charactersIn:"[]"))),port:port)
    }
    static func check(_ printer:Printer) -> String {
        if printer.connection == "USB" {
            do {
                let output = try run("/usr/sbin/lpinfo",["--timeout","4","--include-schemes","usb","-v"])
                let found = Candidate.wired(output).contains { $0.address == printer.rawAddress }
                return found ? "USB printer detected." : "No matching USB address reported. Check the cable and power, then retry."
            } catch { return "USB discovery is unavailable. Check the cable and Printers & Scanners." }
        }
        guard let address = endpoint(printer.rawAddress) else {
            return "This queue doesn’t expose a supported connection address."
        }
        let connection = NWConnection(to:address,using:.tcp)
        let signal = DispatchSemaphore(value:0)
        let queue = DispatchQueue(label:"SimplePrint.ConnectionTest")
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed: signal.signal()
            default: break
            }
        }
        connection.start(queue:queue)
        defer { connection.cancel() }
        let start = ProcessInfo.processInfo.systemUptime
        if signal.wait(timeout:.now()+5) == .success, case .ready = connection.state {
            let ms = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
            return "Printer port responded in \(ms) ms. This checks connectivity only."
        }
        return "No connection. Check printer power, Wi-Fi and Local Network access. If the address changed, use Add Printer to find it again."
    }
}

struct ConnectionPanel:View {
    let original:Printer
    let finished:()->Void
    @Environment(\.dismiss) var dismiss
    @State private var device:Printer?
    @State private var busy = false
    @State private var result = ""
    @State private var confirm = false
    @State private var timestamp:Date?
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Label(original.name,systemImage:"stethoscope").font(.title2.bold())
            if let p = device {
                LabeledContent("Connection",value:p.connection.isEmpty ? "Unknown" : p.connection)
                LabeledContent("Queue",value:p.queueState)
                LabeledContent("Printer",value:p.status.isEmpty ? "No status reported" : p.status)
                if let hint = p.guidance { Text(hint).foregroundStyle(.secondary) }
            }
            Divider()
            if busy { ProgressView("Checking printer…").controlSize(.small) }
            else { Text(result).fixedSize(horizontal:false,vertical:true).textSelection(.enabled) }
            if let timestamp { LabeledContent("Last check",value:timestamp.formatted()).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Check Again") { check(false) }
                if device?.repairable == true {
                    Button("Resume Queue…") { confirm = true }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.disabled(busy)
        }.padding(24).frame(width:480).interactiveDismissDisabled(busy)
        .onAppear { if timestamp == nil { check(false) } }
        .alert("Enable this printer and accept new jobs?",isPresented:$confirm) {
            Button("Cancel",role:.cancel) {}
            Button("Resume Queue") { check(true) }
        } message: { Text("Waiting jobs from any user may start printing on \(original.name). macOS may ask for administrator approval.") }
    }
    func check(_ resume:Bool) {
        guard !busy else { return }
        busy = true
        app.setupTasks += 1
        let target = device ?? original
        DispatchQueue.global(qos:.userInitiated).async {
            var message = ""
            do {
                if resume { try target.enableQueue(); message = "Queue resumed. " }
            } catch { message = error.localizedDescription + "\n" }
            let latest = printers().first{$0.id == target.id && $0.rawAddress == target.rawAddress}
            let detail = message + (latest.map(ConnectionTest.check) ?? "Queue changed or removed. Reopen Diagnostics.")
            DispatchQueue.main.async {
                app.setupTasks -= 1
                device = latest
                result = detail
                timestamp = Date()
                busy = false
                finished()
            }
        }
    }
}
