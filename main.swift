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
func printers() -> [String] {
    let list = (try? run("/usr/bin/lpstat",["-a"])) ?? ""
    return list.split(separator:"\n").compactMap { line -> String? in
        guard let first = line.split(separator:" ").first,
              first.lowercased() != "simpleprint", !first.contains(":") else { return nil }
        return String(first)
    }.sorted()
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
struct Format: Equatable {
    var landscape = false
    var paper = "Letter"
    var scale = 100.0
    var mono = false
    var custom = false
    var range = ""
    func selection(_ doc:PDFDocument) -> [Int] {
        custom ? pages(range,doc.pageCount) : Array(0..<doc.pageCount)
    }
    func render(_ doc:PDFDocument) -> PDFDocument? {
        let ids = selection(doc)
        guard !ids.isEmpty else { return nil }
        let size = paper == "Letter" ? CGSize(width:612,height:792) : CGSize(width:595,height:842)
        var rect = CGRect(origin:.zero,size:landscape ? CGSize(width:size.height,height:size.width) : size)
        let data = NSMutableData()
        guard let sink = CGDataConsumer(data:data as CFMutableData),
              let ctx = CGContext(consumer:sink,mediaBox:&rect,nil) else { return nil }
        for id in ids {
            guard let page = doc.page(at:id)?.pageRef else { return nil }
            ctx.beginPDFPage(nil)
            let area = rect.insetBy(dx:rect.width*(100-scale)/200,dy:rect.height*(100-scale)/200)
            ctx.concatenate(page.getDrawingTransform(.cropBox,rect:area,rotate:0,preserveAspectRatio:true))
            ctx.clip(to:page.getBoxRect(.cropBox))
            ctx.drawPDFPage(page)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return PDFDocument(data:data as Data)
    }
}
struct Preview: NSViewRepresentable {
    let doc: PDFDocument
    func makeNSView(context:Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.pageBreakMargins = NSEdgeInsets(top:12,left:14,bottom:12,right:14)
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
    @State var devices = [String]()
    var body:some View {
        HStack {
            Picker("Destination",selection:$name) {
                Text("Choose a printer").tag("")
                ForEach(devices,id:\.self) { Text($0.replacingOccurrences(of:"_",with:" ")).tag($0) }
            }
            Button(action:reload) { Image(systemName:"arrow.clockwise") }
                .buttonStyle(.borderless).help("Refresh printers")
        }.onAppear(perform:reload)
    }
    func reload() {
        devices = printers()
        if !devices.contains(name) { name = devices.count == 1 ? devices[0] : "" }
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
    let close:()->Void
    @State var name = UserDefaults.standard.string(forKey:"printer") ?? ""
    @State var format = Format()
    @State var copies = 1
    @State var duplex = "one-sided"
    @State var expanded = false
    @State var result:PDFDocument?
    @State var error = ""
    @State var busy = false
    var body:some View {
        HStack(spacing:16) {
            Group {
                if let result {
                    Preview(doc:result).saturation(format.mono ? 0 : 1)
                } else {
                    Text("Enter pages from 1 to \(source.pageCount)").foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            VStack(alignment:.leading,spacing:16) {
                Label("Print",systemImage:"printer").font(.title2.weight(.semibold))
                ScrollView {
                    VStack(alignment:.leading,spacing:19) {
                        Destination(name:$name)
                        Picker("Pages",selection:$format.custom) {
                            Text("All (\(source.pageCount))").tag(false)
                            Text("Custom").tag(true)
                        }
                        if format.custom {
                            TextField("1–3, 5",text:$format.range).accessibilityLabel("Page range")
                        }
                        Stepper("Copies     \(copies)",value:$copies,in:1...99)
                        Divider()
                        Picker("Layout",selection:$format.landscape) {
                            Text("Portrait").tag(false)
                            Text("Landscape").tag(true)
                        }.pickerStyle(.segmented)
                        Picker("Color",selection:$format.mono) {
                            Text("Color").tag(false)
                            Text("Black & white").tag(true)
                        }
                        Divider()
                        DisclosureGroup("Advanced",isExpanded:$expanded) {
                            VStack(spacing:16) {
                                Picker("Paper",selection:$format.paper) {
                                    Text("US Letter").tag("Letter")
                                    Text("A4").tag("A4")
                                }
                                Picker("Sides",selection:$duplex) {
                                    Text("One-sided").tag("one-sided")
                                    Text("Flip on long edge").tag("two-sided-long-edge")
                                    Text("Flip on short edge").tag("two-sided-short-edge")
                                }
                                Slider(value:$format.scale,in:25...100,step:5) { Text("Scale  \(Int(format.scale))%") }
                            }.padding(.top,14)
                        }
                    }.padding(4)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                HStack {
                    let count = (result?.pageCount ?? 0)*copies
                    Text("\(count) \(count == 1 ? "page" : "pages")").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel",action:close).keyboardShortcut(.cancelAction)
                    Button(busy ? "Sending…" : "Print",action:submit)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(name.isEmpty || result == nil)
                }.controlSize(.large)
            }.padding(22).frame(width:350).glassPanel().disabled(busy)
        }.padding(16).background(.thinMaterial)
        .onChange(of:format,initial:true) { _, _ in result = format.render(source) }
    }
    func submit() {
        guard let data = result?.dataRepresentation(), !name.isEmpty, name.lowercased() != "simpleprint" else { return }
        let args = ["-d",name,"-n",String(copies),"-o","media="+format.paper,"-o","sides="+duplex,
                    "-o","print-color-mode="+(format.mono ? "monochrome" : "color"),
                    "-o","ColorModel="+(format.mono ? "Gray" : "RGB")]
        busy = true
        DispatchQueue.global().async {
            do {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
                try data.write(to:file,options:.withoutOverwriting)
                defer { try? FileManager.default.removeItem(at:file) }
                try run("/usr/bin/lp",args+[file.path])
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
    let connection:NWConnection
    init(_ c:NWConnection) { connection = c }
    func start() {
        connection.start(queue:.global(qos:.userInitiated))
        read()
    }
    func read() {
        connection.receive(minimumIncompleteLength:1,maximumLength:65536) { [self] chunk,_,done,err in
            if let chunk { data.append(chunk) }
            if err != nil || data.count > 128*1024*1024 {
                connection.cancel()
                DispatchQueue.main.async { app.alert("Couldn’t receive the document. Try a smaller file (up to 128 MB).") }
            } else if done {
                connection.cancel()
                DispatchQueue.main.async { [self] in
                    guard data.starts(with:Data("%PDF-".utf8)), let doc = PDFDocument(data:data),
                          doc.pageCount > 0, !doc.isLocked else {
                        app.alert("SimplePrint needs an unlocked PDF. Check your source document.")
                        return
                    }
                    app.show(doc)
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
    func show(_ doc:PDFDocument) {
        let w = window("SimplePrint")
        w.styleMask.insert(.resizable)
        w.contentView = NSHostingView(rootView:Job(source:doc,close:{ [weak w] in w?.close() }))
        w.contentMinSize = NSSize(width:740,height:510)
        w.setContentSize(NSSize(width:960,height:650))
        present(w)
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
    precondition(pages("1-3, 2,5",5) == [0,1,2,4])
    for bad in ["0","1-6","2-1","1,","x"] { precondition(pages(bad,5).isEmpty) }
    let doc = PDFDocument()
    doc.insert(PDFPage(),at:0)
    doc.insert(PDFPage(),at:1)
    var f = Format()
    f.landscape = true
    f.custom = true
    f.range = "2"
    let pdf = f.render(PDFDocument(data:doc.dataRepresentation()!)!)!
    precondition(pdf.pageCount == 1 && pdf.page(at:0)!.bounds(for:.mediaBox).width == 792)
    exit(0)
}
let app = App()
let application = NSApplication.shared
application.delegate = app
application.run()
