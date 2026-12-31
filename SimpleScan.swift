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
    static func pdf(_ pages:[Sheet],searchable:Bool = false) throws -> Data {
        let doc = PDFDocument()
        for item in pages { doc.insert(item.output(),at:doc.pageCount) }
        guard !pages.isEmpty, let data = doc.dataRepresentation(options:searchable ? [PDFDocumentWriteOption.saveTextFromOCROption:true] : [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

final class Studio: NSObject, ObservableObject, ICDeviceBrowserDelegate, IKScannerDeviceViewDelegate {
    let browser = ICDeviceBrowser()
    @Published var pending = [Sheet]()
    @Published var resolved = [String:String]()
    private var resolver = ScanResolver()
    func stage(_ file:URL) throws {
        pending += try Sheet.read(file)
    }

    struct Snapshot {
        let pages:[Sheet]
        let selection:UUID?
    }
    private struct Mark:Equatable {
        let id:UUID
        let angle:Int
        let crop:CGRect?
    }
    private var marks:[Mark] { pages.map { Mark(id:$0.id,angle:$0.angle,crop:$0.crop) } }
    @Published private var saved = [Mark]()
    var dirty:Bool { !pages.isEmpty && marks != saved }
    private var snapshot:Snapshot { Snapshot(pages:pages,selection:selection) }
    @Published private var history = EditHistory<Snapshot>()
    var canUndo:Bool { history.canUndo }
    var canRedo:Bool { history.canRedo }
    private func record() {
        let before = snapshot
        history.record(before)
    }
    func restore(redo:Bool = false) {
        guard pending.isEmpty else { return }
        let now = snapshot
        let target = redo ? history.redo(now) : history.undo(now)
        guard let target else { return }
        pages = target.pages
        selection = target.selection ?? pages.first?.id
        scanning = pages.isEmpty
    }
    func discardPending(retake:Bool = false) {
        guard !pending.isEmpty else { return }
        pending.removeFirst()
        if pending.isEmpty { scanning = retake || pages.isEmpty }
    }
    func accept(all:Bool = false) {
        guard !pending.isEmpty else { return }
        record()
        let count = all ? pending.count : 1
        selection = pending.first?.id
        pages.append(contentsOf:pending.prefix(count))
        pending.removeFirst(count)
        if pending.isEmpty { scanning = false }
    }
    func move(_ from:IndexSet,to:Int) {
        record()
        pages.move(fromOffsets:from,toOffset:to)
    }
    func rotate(_ delta:Int) {
        guard let index else { return }
        record()
        pages[index].angle = (pages[index].angle + delta + 360) % 360
    }
    func crop(_ id:UUID,to rect:CGRect?) {
        guard let index, pages[index].id == id, pages[index].crop != rect else { return }
        record()
        pages[index].crop = rect
    }
    func removePage() {
        guard let index else { return }
        record()
        pages.remove(at:index)
        selection = pages.isEmpty ? nil : pages[min(index,pages.count-1)].id
        scanning = pages.isEmpty
    }
    func newDocument() {
        guard pending.isEmpty else { return }
        if dirty {
            let alert = NSAlert()
            alert.messageText = "Save this document first?"
            alert.informativeText = "Starting a new document clears page edits. Original scans stay in Pictures/SimpleScan."
            alert.addButton(withTitle:"Save PDF…")
            alert.addButton(withTitle:"Cancel")
            alert.addButton(withTitle:"Discard Edits")
            switch alert.runModal() {
            case .alertFirstButtonReturn: save(); guard !dirty else { return }
            case .alertThirdButtonReturn: break
            default: return
            }
        }
        history = EditHistory<Snapshot>()
        pages = []
        selection = nil
        saved = []
        scanning = true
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
        return !scanner.isEmpty && [printer.originalName,printer.name,printer.id,printer.options["printer-make-and-model"] ?? ""]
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
        if String(describing:scanner.transportType).lowercased().contains("usb") {
            let matches = queues.filter { $0.connection == "USB" && Studio.matches($0,name) }
            return (matches.count == 1 ? matches[0].name : name)+" · USB"
        }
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
        resolver.reset()
        resolved = [:]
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
                self.resolved = self.resolved.filter { self.services.contains($0.key) }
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
        browser.stop()
        device = nil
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
    var index:Int? { pages.firstIndex { $0.id == selection } }
    func start() {
        guard browser.delegate == nil else { return }
        resolver.resolved = { [weak self] label,address in
            guard let self, self.services.contains(label) else { return }
            self.resolved[label] = address
        }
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
        
    }
    func deviceBrowser(_ browser:ICDeviceBrowser,didRemove old:ICDevice,moreGoing:Bool) {
        devices.removeAll { $0 === old }
        if device === old { device = nil }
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
        var recorded = false
        for url in urls {
            do {
                let batch = try Sheet.read(url)
                if !recorded { record(); recorded = true }
                pages += batch
                selection = batch.first?.id
            } catch { warning = "Couldn’t open " + url.lastPathComponent + ". Try an unlocked PDF or image." }
        }
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf,.jpeg,.png,.tiff,.heic]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls); if !pages.isEmpty { scanning = false } }
    }
    func writePDF(to url:URL,searchable:Bool = false) throws {
        try Sheet.pdf(pages,searchable:searchable).write(to:url,options:.atomic)
        saved = marks
    }
    func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Scan.pdf"
        let search = NSButton(checkboxWithTitle:"Make PDF searchable (on-device)",target:nil,action:nil)
        search.state = UserDefaults.standard.bool(forKey:"scanOCR") ? .on : .off
        search.sizeToFit()
        panel.accessoryView = search
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try writePDF(to:url,searchable:search.state == .on); UserDefaults.standard.set(search.state == .on,forKey:"scanOCR") }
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

struct Workspace: View {
    @ObservedObject var model:Studio
    @StateObject private var direct = DirectScanner()
    @StateObject private var catalog = ScannerList()
    var body:some View {
        HStack(spacing:0) {
            if !model.pages.isEmpty {
            List(selection:Binding<UUID?>(get:{ model.scanning ? nil : model.selection },set:{ id in
                guard let id else { return }
                model.selection = id
                model.scanning = false
            })) {
                ForEach(Array(model.pages.enumerated()),id:\.element.id) { i,item in
                    HStack(spacing:12) {
                        PageThumbnail(item:item).equatable()
                        Text("Page \(i+1)").monospacedDigit()
                    }.padding(.vertical,4).tag(item.id)
                }.onMove { from,to in model.move(from,to:to) }
            }.listStyle(.sidebar).disabled(!model.pending.isEmpty || direct.busy)
            .safeAreaInset(edge:.bottom) {
                if !model.pages.isEmpty && !model.scanning && model.pending.isEmpty { Button("Add PDF or Image…",systemImage:"plus",action:model.choose).keyboardShortcut("o").help("Combine existing PDFs and images with your scans in one PDF.").padding(12) }
            }.frame(width:176)
            Divider()
            }
            VStack(spacing:0) {
                if !model.pending.isEmpty {
                    PendingView(model:model)
                } else if model.scanning {
                    ScanDesk(model:model,direct:direct,catalog:catalog)
                } else if let i = model.index {
                    ReviewDesk(model:model,item:model.pages[i],position:i).id(model.pages[i].id)
                } else {
                    ContentUnavailableView("Select a page",systemImage:"doc")
                }
            }
            .toolbar {
                if model.pending.isEmpty && (!model.pages.isEmpty || model.canUndo || model.canRedo) {
                    Button("New Document",systemImage:"doc.badge.plus",action:model.newDocument)
                        .keyboardShortcut("n").disabled(direct.busy).help("New document (⌘N)")
                    if model.canUndo || model.canRedo {
                    Button("Undo",systemImage:"arrow.uturn.backward") { model.restore() }
                        .keyboardShortcut("z").disabled(!model.canUndo || direct.busy).help("Undo (⌘Z)")
                    Button("Redo",systemImage:"arrow.uturn.forward") { model.restore(redo:true) }
                        .keyboardShortcut("z",modifiers:[.command,.shift]).disabled(!model.canRedo || direct.busy).help("Redo (⇧⌘Z)")
                    }
                }
                if !model.pages.isEmpty && model.pending.isEmpty {
                Picker("View",selection:$model.scanning) {
                    Text("Scan").tag(true)
                    Text("Review (\(model.pages.count))").tag(false)
                }.pickerStyle(.segmented).fixedSize().disabled(direct.busy)
                }
                Button("Show Originals",systemImage:"folder") { NSWorkspace.shared.open(model.folder) }.help("Open the folder containing your original scans")
            }
        }.frame(minWidth:940,minHeight:620).background(Color(nsColor:.windowBackgroundColor))
        .onAppear {
            if CommandLine.arguments.contains("--window-test") {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
                    let caps = "<ScannerCapabilities><PlatenInputCaps><XResolution>150</XResolution><XResolution>300</XResolution><ColorMode>RGB24</ColorMode><ColorMode>Grayscale8</ColorMode></PlatenInputCaps></ScannerCapabilities>"
                    direct.displayName = "Office scanner"
                    direct.profile = try! ScanProfile(ScanLink.address("192.168.1.10",wsd:false),ScanXML(Data(caps.utf8)))
                }
                #if STUDIO_SHOTS
                NSApp.appearance = NSAppearance(named:.aqua)
                let document = StudioShots.document()
                DispatchQueue.main.asyncAfter(deadline:.now()+1.6) {
                    guard let window = NSApp.windows.first(where:{ $0.title == "SimpleScan" && $0.isVisible }) else { exit(4) }
                    StudioShots.save(window,"scan")
                    model.pending = (0..<document.pageCount).map { Sheet(page:document.page(at:$0)!) }
                    DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                        StudioShots.save(window,"preview")
                        model.accept(all:true)
                        DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                            StudioShots.save(window,"review")
                            exit(0)
                        }
                    }
                }
                #else
                DispatchQueue.main.asyncAfter(deadline:.now()+1.2) {
                    model.pending = [Sheet(page:PDFPage()),Sheet(page:PDFPage())]
                    model.accept(all:true)
                    model.rotate(90)
                }
                #endif
            } else { model.start() }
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
        #if !STUDIO_SHOTS
        if CommandLine.arguments.contains("--window-test") {
            DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                precondition(NSApp.activationPolicy() == .regular)
                precondition(NSApp.windows.contains { $0.isVisible && $0.title == "SimpleScan" })
                print("SimpleScan regular window passed")
                exit(0)
            }
        }
        #endif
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
            precondition(wireless.scanBackend == "Epson")
            let testArea = CGRect(x:0,y:0,width:200,height:400)
            let quarter = CGRect(x:0,y:0,width:0.5,height:0.5)
            precondition(CropView.convert(quarter,testArea,0) == CGRect(x:0,y:200,width:100,height:200))
            precondition(CropView.convert(quarter,testArea,90) == CGRect(x:0,y:0,width:100,height:200))
            precondition(CropView.convert(quarter,testArea,180).minX == 100)
            precondition(CropView.convert(quarter,testArea,270).minY == 200)
            let mfp = VendorScan.parse("xerox_mfp:tcp 192.168.1.2|Samsung|SCX",host:"192.168.1.2")
            precondition(mfp.first?.family == "Xerox MFP")
            print("Crop rotation and scanner routing passed")
            let model = Studio()
            let queue = Printer(id:"Office",options:["device-uri":"ipp://192.168.1.10/ipp/print"],standard:false)
            let probes = ScanSource.sources([queue,queue,wireless],[:],saved:"",method:"Auto")
            precondition(probes.count == 1)
            let customWSD = "http://192.168.1.10:8000/ScanService"
            let savedSources = ScanSource.sources([queue],["Office":"http://192.168.1.10/eSCL"],saved:customWSD,method:"WSD")
            precondition(savedSources.count == 1 && savedSources.first?.address == customWSD)
            let endpoints = ScanLink.localEndpoints(["http://192.168.1.11/other\n"+customWSD,customWSD],host:"192.168.1.10")
            precondition(endpoints.count == 1 && endpoints.first?.id == customWSD)
            precondition(CropView.cropBounds(CGRect(x:0,y:0,width:1,height:1)) == nil)
            let inset = CropView.cropBounds(CGRect(x:0,y:0.6,width:0.5,height:0.4))
            precondition(inset?.minX == 0 && inset?.minY == 0 && inset!.width > 0.5)
            let catalog = ScannerList()
            let direct = DirectScanner()
            model.queues = [queue]
            precondition(catalog.choices(model,direct).isEmpty)
            let xml = try! ScanXML(Data("<ScannerCapabilities><PlatenInputCaps><ColorMode>RGB24</ColorMode><XResolution>300</XResolution></PlatenInputCaps></ScannerCapabilities>".utf8))
            let profile = try! ScanProfile(ScanLink.address("192.168.1.10",wsd:false),xml)
            catalog.verified[probes[0]] = profile
            precondition(catalog.choices(model,direct).map(\.id) == [profile.link.id])
            precondition(ScannerChoice.automatic(["a"],saved:"",enabled:true) == "a")
            precondition(ScannerChoice.automatic(["a"],saved:"",enabled:false) == nil)
            precondition(ScannerChoice.automatic(["a","b"],saved:"",enabled:true) == nil)
            precondition(ScannerChoice.automatic(["a","b"],saved:"b",enabled:true) == "b")
            precondition(ScannerChoice.automatic(["a"],saved:"b",enabled:true) == nil)
            precondition(model.pages.isEmpty && model.scanning)
            model.pending = pages
            model.discardPending()
            model.discardPending()
            precondition(model.pending.isEmpty && model.scanning)
            model.pending = pages
            model.accept()
            precondition(model.pages.count == 1 && model.pending.count == 1)
            model.accept()
            precondition(!model.scanning && model.pending.isEmpty)
            model.pending = [a]
            model.scanning = true
            model.discardPending()
            precondition(!model.scanning && model.pages.count == 2)
            model.pending = [b]
            model.discardPending(retake:true)
            precondition(model.scanning && model.pages.count == 2)
            model.scanning = false
            model.removePage()
            model.removePage()
            precondition(model.scanning && model.pages.isEmpty && model.canUndo)
            model.restore()
            precondition(model.pages.count == 1 && !model.scanning && model.canRedo)
            model.restore(redo:true)
            precondition(model.pages.isEmpty)
            model.restore()
            model.rotate(-90)
            precondition(!model.canRedo && model.pages.first?.angle == 270)
            let region = CGRect(x:12,y:12,width:100,height:160)
            model.crop(model.pages[0].id,to:region)
            precondition(model.pages[0].output().bounds(for:.cropBox) == region)
            model.restore()
            precondition(model.pages[0].crop == nil)
            let searchableData = try! Sheet.pdf(pages,searchable:true)
            precondition(PDFDocument(data:searchableData)?.pageCount == pages.count)
            model.pending = [a,b]
            model.accept(all:true)
            precondition(model.pending.isEmpty && model.pages.count == 3)
            model.restore()
            precondition(model.pages.count == 1)
            try! model.writePDF(to:file)
            try! FileManager.default.removeItem(at:file)
            precondition(!model.dirty)
            model.rotate(90)
            precondition(model.dirty)
            model.restore()
            precondition(!model.dirty)
            model.newDocument()
            precondition(model.scanning && model.pages.isEmpty && !model.canUndo && !model.canRedo)
            print("Review undo, redo, crop, rotation, batch acceptance and saved state passed")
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
