import SwiftUI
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
    var status:String {
        let reasons = options["printer-state-reasons"] ?? ""
        if ["offline","not-connected","printer-unreachable","connecting-to-device","shutdown"].contains(where:{ reasons.contains($0) }) { return "Offline" }
        if options["printer-is-accepting-jobs"] == "false" { return "Jobs paused" }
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
func pages(_ input:String, _ count:Int) -> [Int] {
    var set = IndexSet()
    for token in input.replacingOccurrences(of:"–",with:"-").components(separatedBy:",") {
        let parts = token.components(separatedBy:"-").map { $0.trimmingCharacters(in:.whitespaces) }
        guard parts.count <= 2, let a = Int(parts[0]), let b = Int(parts.last!),
              a > 0, a <= b, b <= count else { return [] }
        set.insert(integersIn:(a-1)..<b)
    }
    return Array(set)
}
enum FlipEdge:String, CaseIterable {
    case automatic, long, short
    func sides(twoSided:Bool, landscape:Bool) -> String {
        guard twoSided else { return "one-sided" }
        let shortEdge = self == .short || (self == .automatic && landscape)
        return shortEdge ? "two-sided-short-edge" : "two-sided-long-edge"
    }
}
struct Format: Equatable {
    var landscape = false
    var paper = "Letter"
    var scale = 100.0
    var perSheet = 1
    func sheets(_ pages:Int, copies:Int, duplex:Bool) -> Int {
        let capacity = perSheet * (duplex ? 2 : 1)
        return ((pages + capacity - 1) / capacity) * copies
    }
    var mono = false
    var custom = false
    var range = ""
    var parity = 0
    var reverse = false
    func selection(_ doc:PDFDocument) -> [Int] {
        var ids = (custom || parity == 3) ? pages(range,doc.pageCount) : Array(0..<doc.pageCount)
        if parity == 1 || parity == 2 { ids = ids.filter { $0 % 2 == parity - 1 } }
        if reverse { ids.reverse() }
        return ids
    }
    func render(_ doc:PDFDocument) -> Data? {
        let ids = selection(doc)
        guard !ids.isEmpty else { return nil }
        let size = paper == "Letter" ? CGSize(width:612,height:792) : CGSize(width:595,height:842)
        var rect = CGRect(origin:.zero,size:landscape ? CGSize(width:size.height,height:size.width) : size)
        let data = NSMutableData()
        guard let sink = CGDataConsumer(data:data as CFMutableData),
              let ctx = CGContext(consumer:sink,mediaBox:&rect,nil) else { return nil }
        let short = Int(Double(perSheet).squareRoot())
        let long = perSheet / short
        let columns = landscape ? long : short
        let rows = landscape ? short : long
        let width = rect.width / CGFloat(columns)
        let height = rect.height / CGFloat(rows)
        for (index,id) in ids.enumerated() {
            guard !Task.isCancelled, let page = doc.page(at:id)?.pageRef else { return nil }
            let slot = index % perSheet
            if slot == 0 { ctx.beginPDFPage(nil) }
            let cell = CGRect(x:CGFloat(slot % columns)*width,y:CGFloat(rows-1-slot/columns)*height,width:width,height:height)
            let area = cell.insetBy(dx:width*(100-scale)/200,dy:height*(100-scale)/200)
            ctx.saveGState()
            ctx.clip(to:cell)
            ctx.concatenate(page.getDrawingTransform(.cropBox,rect:area,rotate:0,preserveAspectRatio:true))
            ctx.clip(to:page.getBoxRect(.cropBox))
            ctx.drawPDFPage(page)
            ctx.restoreGState()
            if slot == perSheet-1 || index == ids.count-1 { ctx.endPDFPage() }
        }
        ctx.closePDF()
        return data as Data
    }
}
struct Preview: NSViewRepresentable {
    let doc: PDFDocument
    final class Coordinator:NSObject {
        weak var view:PDFView?
        let badge = NSTextField(labelWithString:"")
        var hide:DispatchWorkItem?
        @objc func scrolled(_ note:Notification) {
            guard let view, let doc = view.document, let page = view.currentPage else { return }
            let index = doc.index(for:page)
            guard index < doc.pageCount else { return }
            badge.stringValue = "  Page \(index+1) of \(doc.pageCount)  "
            badge.isHidden = false
            hide?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.badge.isHidden = true }
            hide = work
            DispatchQueue.main.asyncAfter(deadline:.now()+1.5,execute:work)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context:Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.pageBreakMargins = NSEdgeInsets(top:12,left:14,bottom:12,right:14)
        let c = context.coordinator
        c.view = view
        let badge = c.badge
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
        badge.layer?.cornerRadius = 10
        badge.textColor = .white
        badge.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        view.addSubview(badge)
        NSLayoutConstraint.activate([badge.centerXAnchor.constraint(equalTo:view.centerXAnchor),badge.topAnchor.constraint(equalTo:view.topAnchor,constant:18),badge.heightAnchor.constraint(equalToConstant:22)])
        NotificationCenter.default.addObserver(c,selector:#selector(Coordinator.scrolled(_:)),name:.PDFViewPageChanged,object:view)
        if let clip = view.subviews.compactMap({$0 as? NSScrollView}).first?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(c,selector:#selector(Coordinator.scrolled(_:)),name:NSView.boundsDidChangeNotification,object:clip)
        }
        return view
    }
    func updateNSView(_ view:PDFView,context:Context) {
        if view.document !== doc {
            view.document = doc
            view.autoScales = true
        }
    }
}
struct Destination: View {
    @Binding var name:String
    var readiness:(Bool)->Void = { _ in }
    @State var showing = false
    @State var devices = [Printer]()
    @State var loaded = false
    @State var refreshing = false
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text("Destination").fontWeight(.medium)
                Spacer()
                Button(action:reload) { Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh printers").disabled(refreshing)
            }
            Button {
                showing = true
                reload()
            } label: {
                HStack {
                    Image(systemName:"printer")
                    Text(devices.first(where:{$0.id == name}).map(title) ?? (name.isEmpty ? "Choose a printer" : loaded ? "Printer unavailable" : "Loading…"))
                        .lineLimit(2)
                    Spacer()
                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                }.padding(5).contentShape(Rectangle())
            }.popover(isPresented:$showing) {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text("Choose a printer").font(.headline)
                        Spacer()
                        Button("Refresh",action:reload).disabled(refreshing)
                    }
                    if devices.isEmpty { Text(refreshing ? "Looking for printers…" : "No printers found") }
                    ScrollView {
                        VStack(spacing:2) {
                            ForEach(devices) { p in
                                Button {
                                    name = p.id
                                    readiness(p.available)
                                    showing = false
                                } label: {
                                    HStack(spacing:12) {
                                        if let icon = p.icon {
                                            Image(nsImage:icon).resizable().scaledToFit().frame(width:32,height:32)
                                        } else { Image(systemName:"printer").frame(width:32) }
                                        VStack(alignment:.leading) {
                                            Text(title(p))
                                            Text([p.connection,p.status].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if name == p.id { Image(systemName:"checkmark").foregroundStyle(Color.accentColor) }
                                    }.padding(9).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(!p.available || refreshing)
                            }
                        }
                    }.frame(height:min(320,CGFloat(devices.count)*66))
                }.padding(18).frame(width:340)
            }
            if let p = devices.first(where:{$0.id == name}) {
                HStack {
                    if let icon = p.icon {
                        Image(nsImage:icon).resizable().scaledToFit().frame(width:24,height:24)
                    } else { Image(systemName:"printer") }
                    Text([p.connection,p.status,p.standard ? "Default" : ""].filter{!$0.isEmpty}.joined(separator:" · "))
                }.font(.callout).foregroundStyle(.secondary)
            } else if loaded && devices.isEmpty {
                Text("Add a printer in System Settings, then refresh.").foregroundStyle(.secondary)
            }
        }.onAppear(perform:reload)
    }
    func title(_ p:Printer) -> String {
        let same = devices.filter { $0.name == p.name }
        var label = p.name
        if same.count > 1 {
            let unique = !p.connection.isEmpty && same.filter{$0.connection == p.connection}.count == 1
            label += " — " + (unique ? p.connection : p.id)
        }
        return label + (p.standard ? " (Default)" : "")
    }
    func reload() {
        guard !refreshing else { return }
        refreshing = true
        DispatchQueue.global().async {
            let found = printers()
            DispatchQueue.main.async {
                readiness(found.contains { $0.id == name && $0.available })
                devices = found
                loaded = true
                refreshing = false
            }
        }
    }
}
extension View {
    @ViewBuilder func glassPanel() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular,in:RoundedRectangle(cornerRadius:24))
        } else {
            self.background(.regularMaterial,in:RoundedRectangle(cornerRadius:22))
        }
    }
}
struct Job: View {
    let source:PDFDocument
    let bytes:Data
    let close:()->Void
    @State var name = UserDefaults.standard.string(forKey:"printer") ?? ""
    @State var format = Format()
    @State var quantity = "1"
    var copies:Int { guard let n = Int(quantity), (1...99).contains(n) else { return 0 }; return n }
    @State var ready = false
    @State var rendered:Format?
    @State var output:Data?
    var layout:Format { var value = format; value.mono = false; return value }
    @State var twoSided = false
    @State var flip = FlipEdge.automatic
    @State var quality = 0
    @State var collate = true
    var duplex:String { flip.sides(twoSided:twoSided,landscape:format.landscape) }
    @State var expanded = false
    @State var result:PDFDocument?
    @State var error = ""
    @State var busy = false
    var body:some View {
        HStack(spacing:16) {
            Group {
                if rendered != layout {
                    ProgressView("Preparing preview…")
                } else if let result {
                    Preview(doc:result).saturation(format.mono ? 0 : 1)
                } else {
                    Text(format.parity != 3 ? "No matching pages. Check Pages." : "Enter pages from 1 to \(source.pageCount)").foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            VStack(alignment:.leading,spacing:16) {
                Label("Print",systemImage:"printer").font(.title2.weight(.semibold))
                ScrollView {
                    VStack(alignment:.leading,spacing:19) {
                        Destination(name:$name,readiness:{ ready = $0 })
                        Picker("Pages",selection:$format.parity) {
                            Text("All (\(source.pageCount))").tag(0)
                            Text("Odd pages").tag(1)
                            Text("Even pages").tag(2)
                            Text("Custom").tag(3)
                        }
                        if format.parity == 3 {
                            TextField("1–3, 5",text:$format.range).accessibilityLabel("Page range")
                        }
                        HStack {
                            Text("Copies")
                            Spacer()
                            Button { quantity = String(max(1,copies-1)) } label: { Image(systemName:"minus") }.disabled(copies <= 1).accessibilityLabel("Fewer copies")
                            TextField("1",text:$quantity).frame(width:50).multilineTextAlignment(.center).accessibilityLabel("Copies")
                            Button { quantity = String(min(99,copies+1)) } label: { Image(systemName:"plus") }.disabled(copies >= 99).accessibilityLabel("More copies")
                        }
                        if copies == 0 { Text("Enter 1 to 99 copies.").foregroundStyle(.red) }
                        Divider()
                        Picker("Layout",selection:$format.landscape) {
                            Text("Portrait").tag(false)
                            Text("Landscape").tag(true)
                        }.pickerStyle(.segmented)
                        Picker("Color",selection:$format.mono) {
                            Text("Color").tag(false)
                            Text("Black & white").tag(true)
                        }.pickerStyle(.segmented)
                        Picker("Sides",selection:$twoSided) {
                            Text("One-sided").tag(false)
                            Text("Two-sided").tag(true)
                        }.pickerStyle(.segmented)
                        Divider()
                        Button {
                            withAnimation(.easeInOut(duration:0.16)) { expanded.toggle() }
                        } label: {
                            HStack {
                                Text("Advanced").fontWeight(.medium)
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(expanded ? 90 : 0))
                            }.padding(.horizontal,3).frame(maxWidth:.infinity,minHeight:44)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                        if expanded { advanced }

                    }.padding(4)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                HStack {
                    let count = format.selection(source).count
                    let total = count * copies
                    let sheets = format.sheets(count,copies:copies,duplex:twoSided)
                    VStack(alignment:.leading) {
                        Text("\(sheets) \(sheets == 1 ? "sheet" : "sheets")")
                        Text("\(total) \(total == 1 ? "page" : "pages")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel",action:close).keyboardShortcut(.cancelAction)
                    Button(busy ? "Sending…" : "Print",action:submit)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(!ready || copies == 0 || rendered != layout || result == nil)
                }.controlSize(.large)
            }.padding(22).frame(width:350).glassPanel().disabled(busy)
        }.padding(16).background(.thinMaterial)
         .task(id:layout) {
            let plan = layout
            let input = bytes
            if rendered != nil { try? await Task.sleep(nanoseconds:80_000_000) }
            guard !Task.isCancelled else { return }
            let task = Task.detached(priority:.userInitiated) { () -> Data? in
                guard let doc = PDFDocument(data:input) else { return nil }
                return plan.render(doc)
            }
            let data = await withTaskCancellationHandler(operation:{ await task.value }, onCancel:{ task.cancel() })
            guard !Task.isCancelled else { return }
            output = data
            result = data.flatMap { PDFDocument(data:$0) }
            rendered = plan
        }
    }
    private var advanced:some View {
        VStack(alignment:.leading,spacing:16) {
            Picker("Flip on",selection:$flip) {
                Text(format.landscape ? "Auto (short edge)" : "Auto (long edge)").tag(FlipEdge.automatic)
                Text("Long edge").tag(FlipEdge.long)
                Text("Short edge").tag(FlipEdge.short)
            }.disabled(!twoSided)
            Picker("Paper",selection:$format.paper) {
                Text("US Letter").tag("Letter")
                Text("A4").tag("A4")
            }
            Picker("Pages per sheet",selection:$format.perSheet) {
                ForEach([1,2,4,6,9,16],id:\.self) { n in Text("\(n)").tag(n) }
            }
            HStack {
                Text("Scale")
                Slider(value:$format.scale,in:10...200,step:1).accessibilityLabel("Scale")
                Text("\(Int(format.scale))%").monospacedDigit()
                Button("Fit") { format.scale = 100 }
            }
            if format.scale > 100 { Text("Enlarging can crop the edges.").font(.caption) }
            Picker("Quality",selection:$quality) {
                Text("Printer default").tag(0)
                Text("Draft").tag(3)
                Text("Normal").tag(4)
                Text("High").tag(5)
            }
            Toggle("Reverse page order",isOn:$format.reverse)
            Toggle("Collate copies",isOn:$collate).disabled(copies == 1)
        }
    }
    func submit() {
        guard ready, copies > 0, rendered == layout, let data = output, !name.isEmpty, name.lowercased() != "simpleprint" else { return }
        let queue = name
        var args = ["-d",queue,"-n",String(copies),"-o","media="+format.paper,"-o","sides="+duplex,
                    "-o","print-color-mode="+(format.mono ? "monochrome" : "color"),
                    "-o","ColorModel="+(format.mono ? "Gray" : "RGB")]
        if quality != 0 { args += ["-o","print-quality="+String(quality)] }
        if copies > 1 { args += ["-o",collate ? "Collate=True" : "Collate=False"] }
        let arguments = args
        busy = true
        DispatchQueue.global().async {
            do {
                guard printers().contains(where:{$0.id == queue && $0.available}) else { throw Failure("Printer unavailable. Refresh and choose a printer.") }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
                try data.write(to:file,options:.withoutOverwriting)
                defer { try? FileManager.default.removeItem(at:file) }
                try run("/usr/bin/lp",arguments+[file.path])
                DispatchQueue.main.async { close() }
            } catch {
                DispatchQueue.main.async { self.error = error.localizedDescription; busy = false }
            }
        }
    }
}

struct SettingsPane:View {
    @AppStorage("printer") var name = ""
    @State var active = installed()
    @State var login = SMAppService.mainApp.status == .enabled
    @State var note = ""
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            Label("SimplePrint",systemImage:"printer.fill").font(.title.weight(.semibold))
            Text(active ? "Choose SimplePrint in the print dialog. Leave copies set to one there." : "Add SimplePrint to your Mac’s printer list. Your Mac may ask for an administrator password.")
            Button(active ? "Remove SimplePrint Printer" : "Add SimplePrint Printer",action:configure)
                .buttonStyle(.borderedProminent)
            Divider()
            Destination(name:$name)
            Toggle("Open at login",isOn:$login).onChange(of:login) { _, enabled in
                do {
                    if enabled { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                    if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                } catch { note = error.localizedDescription }
            }
            Text("Keep SimplePrint running to receive documents. Closing this window leaves it running.").foregroundStyle(.secondary)
            if !note.isEmpty { Text(note).textSelection(.enabled) }
            HStack {
                Button("Quit SimplePrint") { NSApp.terminate(nil) }
                Spacer()
                Button("Done") { NSApp.keyWindow?.close() }.keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width:450).background(.regularMaterial)
    }
    func configure() {
        do {
            guard let path = Bundle.main.path(forResource:"SimplePrint",ofType:"ppd") else { throw Failure("Missing printer definition.") }
            if !active, (try? run("/usr/bin/lpstat",["-v","SimplePrint"])) != nil {
                throw Failure("Another printer already uses this name.")
            }
            guard active == installed() else { active = installed(); return }
            let args = active ? ["-x","SimplePrint"] : ["-p","SimplePrint","-E","-D","SimplePrint","-v",uri,"-P",path,"-o","printer-is-shared=false"]
            let command = (["/usr/sbin/lpadmin"]+args).map { "'" + $0.replacingOccurrences(of:"'",with:"'\\''") + "'" }.joined(separator:" ")
            let script = "on run argv\n do shell script (item 1 of argv) with administrator privileges\nend run"
            try run("/usr/bin/osascript",["-e",script,command])
            active = installed()
            note = ""
        } catch { note = error.localizedDescription }
    }
}
final class Receiver {
    var data = Data()
    var announced = false
    var panel:NSWindow?
    let connection:NWConnection
    init(_ c:NWConnection) { connection = c }
    func start() {
        connection.start(queue:.global(qos:.userInitiated))
        read()
    }
    func read() {
        connection.receive(minimumIncompleteLength:1,maximumLength:262144) { [self] chunk,_,done,err in
            if let chunk { data.append(chunk) }
            if !announced && data.starts(with:Data("%PDF-".utf8)) {
                announced = true
                DispatchQueue.main.async { [self] in panel = app.beginJob() }
            }
            if done && data.isEmpty { connection.cancel(); return }
            if err != nil || data.count > 128*1024*1024 {
                connection.cancel()
                DispatchQueue.main.async { [self] in panel?.close(); app.alert("Couldn’t receive the document. Try a smaller file (up to 128 MB).") }
            } else if done {
                connection.cancel()
                DispatchQueue.main.async { [self] in
                    guard data.starts(with:Data("%PDF-".utf8)), let doc = PDFDocument(data:data),
                          doc.pageCount > 0, !doc.isLocked else {
                        panel?.close()
                        app.alert("SimplePrint needs an unlocked PDF. Check your source document.")
                        return
                    }
                    if let panel, panel.isVisible { app.show(doc,data,in:panel) }
                }
            } else { read() }
        }
    }
}
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var listener:NWListener?
    var windows = [NSWindow]()
    var prefs:NSWindow?
    func applicationDidFinishLaunching(_ notification:Notification) {
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:49371)
            let server = try NWListener(using:params)
            listener = server
            server.newConnectionHandler = { Receiver($0).start() }
            server.stateUpdateHandler = { state in
                if case .failed(let error) = state { self.alert(error.localizedDescription) }
            }
            server.start(queue:.main)
            let launch = NSAppleEventManager.shared().currentAppleEvent
            let login = launch?.paramDescriptor(forKeyword:0x70726474)?.enumCodeValue == 0x6c6f6769
            if !installed() || !login { settings() }
        } catch { alert(error.localizedDescription) }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        settings()
        return true
    }
    func settings() {
        if let prefs { present(prefs); return }
        let w = window("SimplePrint Settings")
        prefs = w
        w.contentView = NSHostingView(rootView:SettingsPane())
        w.setContentSize(w.contentView!.fittingSize)
        present(w)
    }
    func beginJob() -> NSWindow {
        let w = window("SimplePrint")
        w.styleMask.insert(.resizable)
        w.contentView = NSHostingView(rootView:ProgressView("Receiving document…").frame(maxWidth:.infinity,maxHeight:.infinity))
        w.contentMinSize = NSSize(width:740,height:510)
        w.setContentSize(NSSize(width:960,height:650))
        present(w)
        return w
    }
    func show(_ doc:PDFDocument,_ bytes:Data,in w:NSWindow) {
        w.contentView = NSHostingView(rootView:Job(source:doc,bytes:bytes,close:{ [weak w] in w?.close() }))
    }
    func window(_ title:String) -> NSWindow {
        let w = NSWindow(contentRect:.zero,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        windows.append(w)
        return w
    }
    func windowWillClose(_ notification:Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if prefs === w { prefs = nil }
        windows.removeAll { $0 === w }
    }
    func present(_ w:NSWindow) {
        w.center()
        NSApp.activate(ignoringOtherApps:true)
        w.makeKeyAndOrderFront(nil)
    }
    func alert(_ message:String) {
        let a = NSAlert()
        a.messageText = "SimplePrint"
        a.informativeText = message
        NSApp.activate(ignoringOtherApps:true)
        a.runModal()
    }
}
if CommandLine.arguments.contains("--test") {
    let usb = Printer(id:"EPSON_ET_2850_Series",options:["printer-info":"Office Printer (USB)","device-uri":"usb://EPSON","printer-state":"3"],standard:true)
    let lan = Printer(id:"Office_Printer",options:["printer-info":"Office Printer (WIRELESS)","device-uri":"dnssd://EPSON","printer-state-reasons":"marker-supply-low-warning"],standard:false)
    precondition(usb.name == "Office Printer (USB)" && usb.connection == "USB" && usb.status == "Idle")
    precondition(lan.name == "Office Printer (WIRELESS)" && lan.connection == "Network" && lan.status == "Low ink or toner")
    precondition(Printer(id:"alias",options:["device-uri":uri],standard:false).virtual)
    precondition(Printer(id:"simpleprint",options:[:],standard:false).virtual)
    precondition(pages("1-3, 2,5",5) == [0,1,2,4])
    for bad in ["0","1-6","2-1","1,","x"] { precondition(pages(bad,5).isEmpty) }
    let doc = PDFDocument()
    doc.insert(PDFPage(),at:0)
    doc.insert(PDFPage(),at:1)
    var f = Format()
    for wide in [false,true] {
        precondition(FlipEdge.automatic.sides(twoSided:true,landscape:wide) == (wide ? "two-sided-short-edge" : "two-sided-long-edge"))
        precondition(FlipEdge.long.sides(twoSided:true,landscape:wide) == "two-sided-long-edge")
        precondition(FlipEdge.short.sides(twoSided:true,landscape:wide) == "two-sided-short-edge")
        for edge in FlipEdge.allCases { precondition(edge.sides(twoSided:false,landscape:wide) == "one-sided") }
    }
    f.reverse = true
    precondition(f.selection(doc) == [1,0])
    f.parity = 1
    precondition(f.selection(doc) == [0])
    f.parity = 2
    precondition(f.selection(doc) == [1])
    f = Format()
    f.landscape = true
    f.custom = true
    f.range = "2"
    let pdf = PDFDocument(data:f.render(PDFDocument(data:doc.dataRepresentation()!)!)!)!
    precondition(pdf.pageCount == 1 && pdf.page(at:0)!.bounds(for:.mediaBox).width == 792)
    f = Format()
    f.perSheet = 2
    f.scale = 125
    precondition(f.sheets(5,copies:3,duplex:true) == 6)
    precondition(f.sheets(5,copies:3,duplex:false) == 9)
    precondition(PDFDocument(data:f.render(PDFDocument(data:doc.dataRepresentation()!)!)!)?.pageCount == 1)
    precondition(!Printer(id:"offline",options:["printer-state-reasons":"offline-report"],standard:false).available)
    precondition(!Printer(id:"paused",options:["printer-state":"5"],standard:false).available)
    precondition(usb.available)
    exit(0)
}
let app = App()
let application = NSApplication.shared
application.delegate = app
application.run()
