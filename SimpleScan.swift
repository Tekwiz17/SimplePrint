import SwiftUI
import Network
import Quartz
import ImageCaptureCore
import UniformTypeIdentifiers
import ImageIO

struct Sheet: Identifiable {
    let id = UUID()
    let page: PDFPage
    var angle = 0
    var crop:CGRect?
    func output() -> PDFPage {
        let result = page.copy() as! PDFPage
        result.rotation = (page.rotation + angle) % 360
        if let crop { result.setBounds(crop,for:.cropBox) }
        return result
    }
    static func read(_ url: URL) throws -> [Sheet] {
        if let doc = PDFDocument(url:url), !doc.isLocked, doc.pageCount > 0 {
            return try (0..<doc.pageCount).map {
                guard let p = doc.page(at:$0) else { throw CocoaError(.fileReadCorruptFile) }
                return Sheet(page:p.copy() as! PDFPage)
            }
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
              CGImageSourceGetCount(source) > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return try (0..<CGImageSourceGetCount(source)).map { i in
            let props = CGImageSourceCopyPropertiesAtIndex(source,i,nil) as? [CFString:Any]
            let dpi = (props?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
            let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:max(props?[kCGImagePropertyPixelWidth] as? Int ?? 8192,props?[kCGImagePropertyPixelHeight] as? Int ?? 8192)]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source,i,options as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
            let size = NSSize(width:Double(image.width)*72/max(1,dpi),height:Double(image.height)*72/max(1,dpi))
            guard let page = PDFPage(image:NSImage(cgImage:image,size:size)) else { throw CocoaError(.fileReadCorruptFile) }
            return Sheet(page:page)
        }
    }
    static func pdf(_ pages:[Sheet]) throws -> Data {
        let doc = PDFDocument()
        for item in pages { doc.insert(item.output(),at:doc.pageCount) }
        guard !pages.isEmpty, let data = doc.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

final class Studio: NSObject, ObservableObject, ICDeviceBrowserDelegate, IKScannerDeviceViewDelegate {
    let browser = ICDeviceBrowser()
        @Published var pending = [Sheet]()
        @Published var resolved = [String:String]()
        private var resolver = ScanResolver()
        func stage(_ file:URL) throws {
            let batch = try Sheet.read(file)
            pending += batch
        }
        func accept() {
            guard !pending.isEmpty else { return }
            let page = pending.removeFirst()
            pages.append(page)
            selection = page.id
            dirty = true
            if pending.isEmpty { scanning = false }
        }
    @Published var queues = [Printer]()
    @Published var looking = false
    private var refreshTask:Task<Void,Never>?
    static func key(_ name:String) -> String {
        name.lowercased().components(separatedBy:CharacterSet.alphanumerics.inverted)
            .filter { !["series","airprint","bonjour","network","wireless"].contains($0) }.joined()
    }
    static func matches(_ printer:Printer,_ label:String) -> Bool {
        let scanner = key(label)
        return !scanner.isEmpty && [printer.name,printer.id,printer.options["printer-make-and-model"] ?? ""]
            .contains { key($0) == scanner }
    }
    func candidates(_ p:Printer) -> [ICScannerDevice] {
        devices.filter { scanner in
            !String(describing:scanner.transportType).lowercased().contains("usb") &&
            Studio.matches(p,scanner.name ?? "")
        }
    }
    func label(_ scanner:ICScannerDevice) -> String {
        let name = scanner.name ?? "Scanner"
        if String(describing:scanner.transportType).lowercased().contains("usb") { return name+" · USB" }
        let linked = queues.filter { p in
            guard p.connection != "USB" else { return false }
            let found = candidates(p)
            return found.count == 1 && found.first === scanner
        }
        if linked.count == 1, let p = linked.first { return p.name+" · SimplePrint" }
        return name
    }
    @Published private var advertised = [String:Set<String>]()
    @Published private var denied = Set<String>()
    private var searches = [NWBrowser]()
    var services:[String] { Set(advertised.values.flatMap { $0 }).sorted() }
    var networkBlocked:Bool { !denied.isEmpty }
    private func findNetworkScanners() {
        searches.forEach { $0.cancel() }
        searches.removeAll()
        advertised = [:]
        denied = []
        for kind in ["_uscan._tcp","_uscans._tcp","_scanner._tcp"] {
            let search = NWBrowser(for:.bonjour(type:kind,domain:"local."),using:.tcp)
            search.browseResultsChangedHandler = { [weak self,weak search] results,_ in
                guard let self, let search, self.searches.contains(where:{ $0 === search }) else { return }
                self.advertised[kind] = Set(results.compactMap { item -> String? in
                    if case let .service(name,_,_,_) = item.endpoint { self.resolver.find(name,type:kind); return name }
                    return nil
                })
            }
            search.stateUpdateHandler = { [weak self,weak search] state in
                guard let self, let search, self.searches.contains(where:{ $0 === search }) else { return }
                switch state {
                case .waiting(.dns(let code)), .failed(.dns(let code)):
                    if code == -65570 { self.denied.insert(kind) }
                case .ready: self.denied.remove(kind)
                default: break
                }
            }
            searches.append(search)
            search.start(queue:.main)
        }
    }
    func refreshQueues() {
        findNetworkScanners()
        refreshTask?.cancel()
        looking = true
        refreshTask = Task {
            let found = await Task.detached(priority:.utility) { printers() }.value
            guard !Task.isCancelled else { return }
            await MainActor.run { self.queues = found }
            try? await Task.sleep(nanoseconds:3_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { self.looking = false }
        }
    }
    func retry() {
        guard device == nil else { return }
        browser.stop()
        devices = []
        refreshQueues()
        browser.start()
    }
    let folder = URL.picturesDirectory.appendingPathComponent("SimpleScan",isDirectory:true)
    @Published var devices = [ICScannerDevice]()
    @Published var device: ICScannerDevice?
    @Published var pages = [Sheet]()
    @Published var selection: UUID?
    @Published var warning: String?
    @Published var scanning = true
    @Published var dirty = false
    var index:Int? { pages.firstIndex { $0.id == selection } }
    func start() {
        guard browser.delegate == nil else { return }
        resolver.resolved = { [weak self] label,address in self?.resolved[label] = address }
        do { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        catch { warning = error.localizedDescription; return }
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue:ICDeviceTypeMask.scanner.rawValue | ICDeviceLocationTypeMask.local.rawValue | ICDeviceLocationTypeMask.remote.rawValue)!
        refreshQueues()
        browser.start()
    }
    func deviceBrowser(_ browser:ICDeviceBrowser,didAdd newDevice:ICDevice,moreComing:Bool) {
        guard let scanner = newDevice as? ICScannerDevice, !devices.contains(scanner) else { return }
        devices.append(scanner)
        if device == nil { device = scanner }
    }
    func deviceBrowser(_ browser:ICDeviceBrowser,didRemove old:ICDevice,moreGoing:Bool) {
        devices.removeAll { $0 === old }
        if device === old { device = devices.first }
    }
    func scannerDeviceView(_ view:IKScannerDeviceView!,didScanTo url:URL!,fileData data:Data!,error:Error!) {
        if let error { warning = error.localizedDescription; return }
        guard let url else { warning = "No file received. Check Pictures/SimpleScan."; return }
        do { try stage(url) } catch { warning = error.localizedDescription }
    }
    func scannerDeviceView(_ view:IKScannerDeviceView!,didEncounterError error:Error!) {
        warning = error?.localizedDescription
    }
    func add(_ urls:[URL]) {
        for url in urls {
            do {
                let batch = try Sheet.read(url)
                pages += batch
                selection = batch.first?.id
                dirty = true
            } catch { warning = "Couldn’t open " + url.lastPathComponent + ". Try an unlocked PDF or image." }
        }
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf,.jpeg,.png,.tiff,.heic]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls); if !pages.isEmpty { scanning = false } }
    }
    func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Scan.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Sheet.pdf(pages).write(to:url,options:.atomic); dirty = false }
        catch { warning = error.localizedDescription }
    }
}

struct Capture: NSViewRepresentable {
    let studio:Studio
    let device:ICScannerDevice
    func makeNSView(context:Context) -> IKScannerDeviceView {
        let view = IKScannerDeviceView(frame:NSRect(x:0,y:0,width:760,height:560))
        view.delegate = studio
        view.hasDisplayModeAdvanced = true
        view.displaysDownloadsDirectoryControl = false
        view.displaysPostProcessApplicationControl = false
        view.downloadsDirectory = studio.folder
        view.documentName = "Scan"
        view.transferMode = .fileBased
        view.scannerDevice = device
        return view
    }
    func updateNSView(_ view:IKScannerDeviceView,context:Context) {
        if view.scannerDevice !== device { view.scannerDevice = device }
    }
    static func dismantleNSView(_ view:IKScannerDeviceView,coordinator:()) {
        view.scannerDevice = nil
        view.delegate = nil
    }
}

struct Review: NSViewRepresentable {
    let sheet:Sheet
    func makeNSView(context:Context) -> PDFView {
        let view = PDFView()
        let doc = PDFDocument()
        doc.insert(sheet.output(),at:0)
        view.document = doc
        view.backgroundColor = .clear
        view.autoScales = true
        return view
    }
    func updateNSView(_ view:PDFView,context:Context) {}
}

struct ScannerHelp:View {
    @ObservedObject var model:Studio
    var body:some View {
        VStack(spacing:10) {
            Text("Keep your Mac and printer on the same home network. Allow SimpleScan to access your local network.")
            if !model.queues.isEmpty {
                Text("Printers in SimplePrint").font(.headline)
                ScrollView {
                    ForEach(model.queues) { printer in
                        HStack {
                            Text(printer.name).lineLimit(2)
                            Spacer()
                            Text(printer.connection == "USB" ? "USB queue" : "Print queue").foregroundStyle(.secondary)
                        }
                    }
                }.frame(height:min(84,CGFloat(model.queues.count)*26))
            }
            if !model.services.isEmpty {
                Text("Scanner services on your network").font(.headline)
                Text(model.services.joined(separator:", ")).lineLimit(3)
                Text("Choose Connect by Network to try direct scanning.")
            } else if !model.looking && !model.networkBlocked {
                Text("No scanner service found. Wake the printer and check that network scanning is enabled.")
            }
        }.frame(maxWidth:420)
    }
}

struct Workspace: View {
    @ObservedObject var model:Studio
    @StateObject private var direct = DirectScanner()
    @State private var network = false
    var body:some View {
        NavigationSplitView {
            List(selection:Binding<UUID?>(get:{ model.scanning ? nil : model.selection },set:{ id in
                guard let id else { return }
                model.selection = id
                model.scanning = false
            })) {
                ForEach(Array(model.pages.enumerated()),id:\.element.id) { i,item in
                    HStack(spacing:12) {
                        Image(nsImage:item.output().thumbnail(of:NSSize(width:108,height:132),for:.cropBox))
                            .resizable().scaledToFit().frame(width:54,height:66).shadow(radius:1)
                        Text("Page \(i+1)").monospacedDigit()
                    }.padding(.vertical,4).tag(item.id)
                }.onMove { from,to in model.pages.move(fromOffsets:from,toOffset:to); model.dirty = true }
            }.listStyle(.sidebar).disabled(!model.pending.isEmpty || direct.busy)
            .safeAreaInset(edge:.bottom) {
                if !model.pages.isEmpty && !model.scanning && model.pending.isEmpty { Button("Add PDF or Image…",systemImage:"plus",action:model.choose).keyboardShortcut("o").help("Combine existing PDFs and images with your scans in one PDF.").padding(12) }
            }.navigationSplitViewColumnWidth(min:168,ideal:190,max:280)
        } detail: {
            VStack(spacing:0) {
                if !model.pending.isEmpty {
                    PendingView(model:model)
                } else if model.scanning {
                    if network {
                        NetworkPanel(model:model,direct:direct).frame(maxWidth:.infinity,maxHeight:.infinity)
                    } else if let device = model.device {
                        Menu(model.label(device)) {
                            ForEach(model.devices,id:\.self) { scanner in
                                Button(model.label(scanner)) { model.device = scanner }
                            }
                        }.lineLimit(1).frame(maxWidth:320).padding(.horizontal,12).padding(.vertical,8).glassPanel(18).padding(10)
                        Capture(studio:model,device:device)
                    } else {
                        ContentUnavailableView {
                            Label(model.networkBlocked ? "Local Network access needed" : "Choose a scanner",systemImage:"scanner")
                        } description: {
                            ScannerHelp(model:model)
                        } actions: {
                            Button("Connect by Network…") { network = true }.buttonStyle(.borderedProminent)
                            Button("Local Network Settings…") {
                                NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
                            }
                            Button("Search Again") { model.retry() }.disabled(model.looking)
                            
                        }
                    }
                } else if let i = model.index {
                    Review(sheet:model.pages[i]).id("\(model.pages[i].id)-\(model.pages[i].angle)")
                } else {
                    ContentUnavailableView("Select a page",systemImage:"doc")
                }
                if !model.pages.isEmpty && model.pending.isEmpty {
                HStack(spacing:12) {
                    if !model.scanning, let i = model.index {
                        Button("Rotate",systemImage:"rotate.right") {
                            model.pages[i].angle = (model.pages[i].angle+90)%360
                            model.dirty = true
                            model.scanning = false
                        }
                        Button("Remove",systemImage:"minus.circle") {
                            model.pages.remove(at:i)
                            model.selection = model.pages.isEmpty ? nil : model.pages[min(i,model.pages.count-1)].id
                            model.dirty = !model.pages.isEmpty
                            if model.pages.isEmpty { model.scanning = true }
                        }
                    }
                    Spacer()
                    Text(model.pages.count == 1 ? "1 page" : "\(model.pages.count) pages").foregroundStyle(.secondary)
                    Button("Save PDF…",action:model.save).buttonStyle(.borderedProminent).keyboardShortcut("s").disabled(model.pages.isEmpty)
                }.padding(.horizontal,16).padding(.vertical,10).glassPanel(20).padding(12)
                }
            }
            .toolbar {
                if model.scanning && model.pending.isEmpty && (model.device != nil || network) {
                    Button(network ? "macOS Scanners" : "Network Scanner") { network.toggle() }.disabled(direct.busy)
                }
                if !model.pages.isEmpty && model.pending.isEmpty {
                Picker("View",selection:$model.scanning) {
                    Text("Scan").tag(true)
                    Text("Review").tag(false)
                }.pickerStyle(.segmented).fixedSize().disabled(direct.busy)
                }
                Button("Show Originals",systemImage:"folder") { NSWorkspace.shared.open(model.folder) }.help("Show originals in Finder")
            }
        }.frame(minWidth:1000,minHeight:670).background(Color(nsColor:.windowBackgroundColor))
        .onAppear {
            if !CommandLine.arguments.contains("--window-test") { model.start() }
        }
        .alert("SimpleScan",isPresented:Binding(get:{model.warning != nil},set:{if !$0 { model.warning = nil }})) {
            Button("OK") { model.warning = nil }
        } message: { Text(model.warning ?? "") }
    }
}

final class AppDelegate:NSObject,NSApplicationDelegate {
    let studio = Studio()
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        if CommandLine.arguments.contains("--window-test") {
            DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                precondition(NSApp.activationPolicy() == .regular)
                precondition(NSApp.windows.contains { $0.isVisible && $0.title == "SimpleScan" })
                print("SimpleScan regular window passed")
                exit(0)
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if !studio.pending.isEmpty {
            let confirm = NSAlert()
            confirm.messageText = "Discard scans waiting for review?"
            confirm.informativeText = "The originals will remain in Pictures/SimpleScan."
            confirm.addButton(withTitle:"Keep Reviewing")
            confirm.addButton(withTitle:"Discard Preview")
            if confirm.runModal() != .alertSecondButtonReturn { return .terminateCancel }
        }
        guard studio.dirty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Save your PDF before quitting?"
        alert.informativeText = "Scans stay in Pictures/SimpleScan. Unsaved page edits will be lost."
        alert.addButton(withTitle:"Save PDF…")
        alert.addButton(withTitle:"Cancel")
        alert.addButton(withTitle:"Discard Edits")
        switch alert.runModal() {
        case .alertFirstButtonReturn: studio.save(); return studio.dirty ? .terminateCancel : .terminateNow
        case .alertThirdButtonReturn: return .terminateNow
        default: return .terminateCancel
        }
    }
}

@main struct SimpleScan:App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    init() {
        if CommandLine.arguments.contains("--test") {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
            let a = Sheet(page:PDFPage(),angle:90)
            let b = Sheet(page:PDFPage(),angle:180)
            try! Sheet.pdf([b,a]).write(to:file)
            let pages = try! Sheet.read(file)
            try! FileManager.default.removeItem(at:file)
            precondition(pages.count == 2 && pages[0].page.rotation == 180 && pages[1].page.rotation == 90)
            let wireless = Printer(id:"Office",options:["device-uri":"dnssd://Office","printer-make-and-model":"EPSON ET-2850 Series, AirPrint"],standard:false)
            precondition(wireless.connection == "Network" && Studio.matches(wireless,"Epson ET 2850"))
            precondition(!Studio.matches(wireless,"Epson ET-2851") && !Studio.matches(wireless,""))
            let model = Studio()
            precondition(model.pages.isEmpty && model.scanning)
            model.pending = pages
            model.accept()
            precondition(model.pages.count == 1 && model.pending.count == 1)
            model.accept()
            precondition(!model.scanning && model.pending.isEmpty)
            model.pages = pages
            model.selection = pages[1].id
            model.pages.move(fromOffsets:IndexSet(integer:1),toOffset:0)
            precondition(model.index == 0)
            model.pages[0].angle = 90
            let result = try! Sheet.pdf(model.pages)
            precondition(PDFDocument(data:result)?.page(at:0)?.rotation == 180)
            precondition(pages[1].page.rotation == 90)
            runNetworkTests()
            print("SimpleScan PDF test passed")
            exit(0)
        }
    }
    var body:some Scene {
        Window("SimpleScan",id:"scan") { Workspace(model:delegate.studio) }
    }
}
