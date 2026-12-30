import Darwin
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Network
import ServiceManagement

final class Receiver {
    var data = Data()
    var announced = false
    let connected = ProcessInfo.processInfo.systemUptime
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
                DispatchQueue.main.async { [self] in panel = app.beginJob(); NSLog("SimplePrint connection to panel: %.1f ms", (ProcessInfo.processInfo.systemUptime-connected)*1000) }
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
    private func observeScanner() {
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(scanClosed(_:)),name:NSWorkspace.didTerminateApplicationNotification,object:nil)
    }
    @objc private func scanClosed(_ note:Notification) {
        if let old = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           old.bundleIdentifier == "com.tekwiz17.SimplePrint" {
            DispatchQueue.main.async {
                UpdateCenter.clearPrevious(UpdateCenter.shared.version)
                if self.receiverStatus == "Unavailable" { try? self.startReceiver() }
            }
        }
        guard let process = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              process.bundleIdentifier == ScanHelper.identifier else { return }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { ScanHelper.refresh(open:false) }
    }
    var setupTasks = 0
    var listener:NWListener?
    var windows = [NSWindow]()
    var prefs:NSWindow?
    var standby:NSWindow?
    var receiverStatus:String {
        guard let listener else { return "Unavailable" }
        switch listener.state {
        case .ready: return "Listening"
        case .failed(_), .cancelled: return "Unavailable"
        default: return "Starting"
        }
    }
    func startReceiver(attempt:Int = 0) throws {
        guard receiverStatus == "Unavailable" else { return }
        listener?.cancel()
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:49371)
            let server = try NWListener(using:params)
            listener = server
            server.newConnectionHandler = { Receiver($0).start() }
            server.stateUpdateHandler = { [weak server] state in
                guard let server, self.listener === server else { return }
                guard case .failed(let error) = state else { return }
                guard case .posix(.EADDRINUSE) = error else { self.alert(error.localizedDescription); return }
                if attempt < 3 {
                    DispatchQueue.main.asyncAfter(deadline:.now()+Double(attempt+1)) {
                        guard self.listener === server else { return }
                        do { try self.startReceiver(attempt:attempt+1) }
                        catch { self.alert(error.localizedDescription) }
                    }
                } else {
                    self.alert("Print receiver unavailable. Another app is using port 49371. Quit other running copies of SimplePrint, then retry in Diagnostics. Don’t send documents until the receiver is listening.")
                }
            }
            server.start(queue:.main)
    }
    // Match only our legacy updater's UUID directories, including unlinked bundles.
    static func legacyCopy(_ url:URL?) -> Bool {
        guard let url, let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else { return false }
        let dir = url.standardizedFileURL.deletingLastPathComponent()
        return url.lastPathComponent == "SimplePrint.app" &&
            UUID(uuidString:dir.lastPathComponent) != nil &&
            dir.deletingLastPathComponent().path == support.appendingPathComponent("SimplePrint/Backups").path
    }
    private var instanceLock:Int32 = -1
    func applicationDidFinishLaunching(_ notification:Notification) {
        if Self.legacyCopy(Bundle.main.bundleURL) {
            alert("Open SimplePrint from Applications instead of Backups.")
            NSApp.terminate(nil)
            return
        }
        let peers = NSRunningApplication.runningApplications(withBundleIdentifier:"com.tekwiz17.SimplePrint")
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
        let old = peers.filter { Self.legacyCopy($0.bundleURL) }
        let lock = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/com.tekwiz17.SimplePrint.lock")
        instanceLock = Darwin.open(lock.path,O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,0o600)
        if instanceLock >= 0 && flock(instanceLock, LOCK_EX | LOCK_NB) != 0 && errno == EWOULDBLOCK {
            peers.first(where:{ !Self.legacyCopy($0.bundleURL) })?.activate(options:[])
            NSApp.terminate(nil)
            return
        }
        observeScanner()
        if !old.isEmpty {
            let prompt = NSAlert()
            prompt.messageText = "Quit old copies of SimplePrint?"
            prompt.informativeText = "An older copy is running from Backups and may be receiving documents. Finish any open print jobs before quitting it."
            prompt.addButton(withTitle:"Quit Old Copies")
            prompt.addButton(withTitle:"Keep Running")
            if prompt.runModal() == .alertFirstButtonReturn {
                for copy in old { copy.terminate() }
            }
        }
        do { try startReceiver() } catch { alert(error.localizedDescription) }
        standby = prepareJob()
        UpdateCenter.shared.schedule()
        DispatchQueue.main.async { ScanHelper.refresh(open:false) }
        NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers == ",", NSApp.keyWindow !== self.prefs {
                self.settings()
                return nil
            }
            return event
        }
        let launch = NSAppleEventManager.shared().currentAppleEvent
        let login = launch?.paramDescriptor(forKeyword:0x70726474)?.enumCodeValue == 0x6c6f6769
        let exists = installed()
        if exists && needsUpdate() {
            do { try updateQueue(allowPrompt:!login) }
            catch { NSLog("SimplePrint printer update pending") }
        }
        if !exists || !login { settings() }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        settings()
        return true
    }
    func settings() {
        if let prefs { present(prefs); return }
        let w = window("Settings")
        w.titlebarAppearsTransparent = false
        prefs = w
        w.styleMask.insert(.resizable)
        w.contentView = NSHostingView(rootView:SettingsPane())
        w.contentMinSize = NSSize(width:730,height:510)
        w.setContentSize(NSSize(width:880,height:645))
        w.setFrameAutosaveName("PrinterSettings")
        present(w)
    }
    func prepareJob() -> NSWindow {
        let w = window("SimplePrint")
        w.styleMask.insert(.resizable)
        w.contentView = NSHostingView(rootView:ProgressView("Receiving document…").frame(maxWidth:.infinity,maxHeight:.infinity))
        w.contentMinSize = NSSize(width:740,height:510)
        w.setContentSize(NSSize(width:960,height:650))
        w.animationBehavior = .none
        w.contentView?.layoutSubtreeIfNeeded()
        return w
    }
    func beginJob() -> NSWindow {
        let w = standby ?? prepareJob()
        standby = nil
        present(w)
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [weak self] in
            guard let self, self.standby == nil else { return }
            self.standby = self.prepareJob()
        }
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
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--verify-update" {
    try PackageCheck.verifyBuild(CommandLine.arguments[2],version:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as! String)
    exit(0)
}
if CommandLine.arguments.contains("--test") {
    let usb = Printer(id:"EPSON_ET_2850_Series",options:["printer-info":"Office Printer (USB)","device-uri":"usb://EPSON","printer-state":"3"],standard:true)
    let lan = Printer(id:"Office_Printer",options:["printer-info":"Office Printer (WIRELESS)","device-uri":"dnssd://EPSON","printer-state-reasons":"marker-supply-low-warning"],standard:false)
    func checkTest(_ condition:Bool,line:Int = #line) {
        guard condition else {
            FileHandle.standardError.write(Data("Test failed in main.swift line \(line)\n".utf8))
            exit(1)
        }
    }
    let backups = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("SimplePrint/Backups")
    checkTest(App.legacyCopy(backups.appendingPathComponent(UUID().uuidString+"/SimplePrint.app")))
    checkTest(!App.legacyCopy(backups.appendingPathComponent("Other/SimplePrint.app")))
    checkTest(!App.legacyCopy(URL(fileURLWithPath:"/Applications/SimplePrint.app")))
    checkTest(usb.name == "Office Printer (USB)" && usb.connection == "USB" && usb.status == "Idle")
    checkTest(lan.name == "Office Printer (WIRELESS)" && lan.connection == "Network" && lan.status == "Low ink or toner")
    checkTest(Printer(id:"alias",options:["device-uri":uri],standard:false).virtual)
    checkTest(Printer(id:"simpleprint",options:[:],standard:false).virtual)
    checkTest(pages("1-3, 2,5",5) == [0,1,2,4])
    for bad in ["0","1-6","2-1","1,","x"] { checkTest(pages(bad,5).isEmpty) }
    let doc = PDFDocument()
    doc.insert(PDFPage(),at:0)
    doc.insert(PDFPage(),at:1)
    var f = Format()
    for wide in [false,true] {
        checkTest(FlipEdge.automatic.sides(twoSided:true,landscape:wide) == (wide ? "two-sided-short-edge" : "two-sided-long-edge"))
        checkTest(FlipEdge.long.sides(twoSided:true,landscape:wide) == "two-sided-long-edge")
        checkTest(FlipEdge.short.sides(twoSided:true,landscape:wide) == "two-sided-short-edge")
        for edge in FlipEdge.allCases { checkTest(edge.sides(twoSided:false,landscape:wide) == "one-sided") }
    }
    f.reverse = true
    checkTest(f.selection(doc) == [1,0])
    f.parity = 1
    checkTest(f.selection(doc) == [0])
    f.parity = 2
    checkTest(f.selection(doc) == [1])
    f = Format()
    f.landscape = true
    f.custom = true
    f.range = "2"
    let pdf = PDFDocument(data:f.render(PDFDocument(data:doc.dataRepresentation()!)!)!)!
    checkTest(pdf.pageCount == 1 && pdf.page(at:0)!.bounds(for:.mediaBox).width == 792)
    f = Format()
    f.perSheet = 2
    f.scale = 125
    checkTest(f.sheets(5,copies:3,duplex:true) == 6)
    checkTest(f.sheets(5,copies:3,duplex:false) == 9)
    checkTest(PDFDocument(data:f.render(PDFDocument(data:doc.dataRepresentation()!)!)!)?.pageCount == 1)
    checkTest(!Printer(id:"offline",options:["printer-state-reasons":"offline-report"],standard:false).available)
    checkTest(!Printer(id:"paused",options:["printer-state":"5"],standard:false).available)
    checkTest(usb.available)
    let ppdSample = "*PPD-Adobe: \"4.3\"\n*ModelName: \"Sample\"\n*PageSize Letter: \"\"\n"
    checkTest((try? LocalPPD.validate(Data(ppdSample.utf8))) != nil)
    checkTest((try? LocalPPD.validate(Data((ppdSample+"*cupsFilter: \"external\"").utf8))) == nil)
    checkTest((try? LocalPPD.validate(Data("invalid".utf8))) == nil)
    let attributes = ["printer-make-and-model":"Office","printer-serial-number":"XY1098","color-supported":"false","sides-supported":"one-sided","marker-levels":"-1,12,104","marker-names":"K,C,M"]
    let black = Printer(id:"mono",options:attributes.merging(["device-uri":"usb://mono"]){$1},standard:false)
    let networkQueue = Printer(id:"lan",options:attributes.merging(["device-uri":"ipp://printer.local"]){$1},standard:false)
    checkTest(black.routes([black,networkQueue]).count == 2 && usb.routes([usb,lan]).count == 1)
    checkTest(black.levels.map(\.value) == [nil,12,nil] && black.low)
    let constrained = black.supported(PrintStyle(Format(),duplex:true))
    checkTest(constrained.mono && !constrained.duplex)
    var plan = Format()
    plan.edits.move(1,to:0,count:2)
    checkTest(plan.selection(doc) == [1,0])
    plan.skipped = [1]
    checkTest(plan.selection(doc) == [0])
    plan.edits.overrides[1] = true
    plan.edits.overrides[0] = false
    checkTest(plan.selection(doc) == [1])
    var changes = EditHistory<PageEdits>()
    changes.record(PageEdits())
    checkTest(changes.undo(plan.edits) == PageEdits())
    checkTest(changes.redo(PageEdits()) == plan.edits)
    _ = changes.undo(plan.edits)
    changes.record(PageEdits())
    checkTest(!changes.canRedo)
    var invalidRange = plan
    invalidRange.parity = 3
    invalidRange.range = "2-1"
    checkTest(invalidRange.selection(doc).isEmpty)
    plan.economy = true
    let sample = NSMutableData()
    var box = CGRect(x:0,y:0,width:612,height:792)
    let sink = CGDataConsumer(data:sample as CFMutableData)!
    let writer = CGContext(consumer:sink,mediaBox:&box,nil)!
    writer.beginPDFPage(nil)
    writer.endPDFPage()
    writer.beginPDFPage(nil)
    writer.setFillColor(gray:0,alpha:1)
    writer.fill(CGRect(x:100,y:100,width:4,height:4))
    writer.endPDFPage()
    writer.closePDF()
    let testDoc = PDFDocument(data:sample as Data)!
    checkTest(looksBlank(testDoc.page(at:0)!))
    checkTest(!looksBlank(testDoc.page(at:1)!))
    checkTest(Format().unchanged(testDoc) && !plan.unchanged(testDoc))
    let light = PDFDocument(data:plan.render(testDoc)!)!
    checkTest(light.pageCount == 1 && !looksBlank(light.page(at:0)!))
    checkTest(Printer(id:"ink",options:["marker-names":"Black","marker-levels":"42"],standard:false).supplies == "Black 42%")
    let gray = try! grayscalePDF(sample as Data)
    let exported = PDFDocument(data:gray)!
    checkTest(exported.pageCount == 2 && !looksBlank(exported.page(at:1)!))
    checkTest(definition() != nil)
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defaults.set(true,forKey:"mono")
    defaults.set("A4",forKey:"paper")
    checkTest(Format.preferred(defaults).mono && Format.preferred(defaults).paper == "A4")
    defaults.removePersistentDomain(forName:suite)
    checkTest(Candidate.endpoint("192.168.1.12") == "ipp://192.168.1.12/ipp/print")
    checkTest(Candidate.endpoint("ipps://office.local:631/print") == "ipps://office.local:631/print")
    for invalid in ["","http://test","ipp://foo@printer","localhost","127.0.0.1:49371","bad name"] {
        checkTest(Candidate.endpoint(invalid) == nil)
    }
    checkTest(Candidate.wired("direct usb://EPSON/ET-2850%20Series?serial=abc").first?.name == "EPSON ET-2850 Series")
    checkTest(ConnectionTest.endpoint("ipp://office.local/ipp/print") != nil)
    checkTest(ConnectionTest.endpoint("socket://192.168.1.2:9100") != nil)
    checkTest(ConnectionTest.endpoint("dnssd://Office%20Printer._ipp._tcp.local./") != nil)
    checkTest(ConnectionTest.endpoint(uri) == nil)
    checkTest(ConnectionTest.endpoint("file:///tmp/test") == nil)
    let pausedQueue = Printer(id:"office",options:["printer-state":"5","device-uri":"ipp://office.local/ipp/print"],standard:false)
    checkTest(pausedQueue.repairable && !pausedQueue.available)
    checkTest(!Printer(id:"SimplePrint",options:pausedQueue.options,standard:false).repairable)
    for (brand,model) in [("Epson","ET-2850"),("HP","ENVY 6055e"),("Canon","TS3522"),("Brother","HL-L2350DW")] {
        let p = Printer(id:"office",options:["printer-info":"Office","printer-device-id":"MFG:"+brand+";MDL:"+model+";"],standard:false)
        checkTest(p.driverRecord?.model == model)
        let c = Candidate(name:"Office Printer",address:"ipp://office.local/ipp/print",evidence:[brand+" "+model])
        checkTest(c.model?.model == model)
    }
    checkTest(DriverRecord.identify(["EPSON ET-2850","Brother HL-L2350DW"]) == nil)
    checkTest(DriverRecord.catalog.count == 83)
    checkTest(DriverRecord.match("Hewlett-Packard OfficeJet Pro 9015e")?.brand == "HP")
    let firstRoute = Printer(id:"cable",options:["device-uri":"usb://A","printer-make-and-model":"Epson ET-2850 Series"],standard:false)
    let secondRoute = Printer(id:"wifi",options:["device-uri":"ipp://A","printer-make-and-model":"EPSON ET 2850, AirPrint"],standard:false)
    checkTest(secondRoute.candidate([firstRoute,secondRoute])?.id == "cable")
    checkTest(secondRoute.candidate([firstRoute,secondRoute,firstRoute]) == nil)
    let controls = DeviceOption.parse("MediaType/Media: *Plain Glossy\nBRResolution/Resolution: 300dpi *600dpi\nCNFeed/Feed: *Auto Rear\nHPEconoMode/Economy: *False True\nUntrusted/Other: A B")
    checkTest(controls.count == 4)
    checkTest(controls.first(where:{$0.id == "MediaType"})?.standard == "Plain")
    checkTest((try? DeviceOption.arguments(["MediaType":"Glossy"],from:controls)) == ["-o","MediaType=Glossy"])
    checkTest((try? DeviceOption.arguments(["CNFeed":"Missing"],from:controls)) == nil)
    let epson = DriverRecord.match("EPSON ET-2850 Series")!
    checkTest(DriverRecord.match("EPSON ET-2850U")?.model == "ET-2850U")
    checkTest(DriverRecord.match("EPSON ET-2850X") == nil)
    for record in DriverRecord.catalog { checkTest(DriverRecord.match(record.id)?.id == record.id) }
    let variants = "first EPSON ET-2850 Series\nsecond EPSON ET-2850 Series\nsecond EPSON ET-2850 Series\nthird EPSON ET-2850U"
    checkTest(epson.installed(variants).count == 2)
    checkTest(epson.offers("* Label: Epson Printer Drivers ET-3850").isEmpty)
    checkTest(epson.installed("id EPSON ET-2850 Series").count == 1)
    checkTest(epson.offers("* Label: EPSON Printer Drivers-1.0\n* Label: HP Printer Drivers-1.0\n* Label: macOS Update").count == 1)
    checkTest(epson.offers("* Label: Epson ET-3850 Printer Driver\n* Label: Epson Firmware").isEmpty)
    for size in ["A4","Letter"] {
        let testPage = PDFDocument(data:try! TestSheet.make(size))!
        checkTest(testPage.pageCount == 1 && !looksBlank(testPage.page(at:0)!))
        checkTest(testPage.page(at:0)!.bounds(for:.mediaBox).width == (size == "A4" ? 595 : 612))
    }
    for reason in ["media-jam-error","cover-open","media-empty","offline"] {
        let blocked = Printer(id:"test",options:["printer-state-reasons":reason],standard:false)
        checkTest(!blocked.available && blocked.guidance != nil)
    }
    checkTest(QueueItem(id:1,title:"Test",state:4,created:0).status == "Held")
    for (brand,names) in Manufacturer.publishers {
        let host = Manufacturer.domains[brand]!.first!
        checkTest(Manufacturer.allowed(URL(string:"https://download."+host+"/file.pkg")!,brand:brand))
        checkTest(!Manufacturer.allowed(URL(string:"https://"+host+".invalid/file.pkg")!,brand:brand))
        checkTest(!Manufacturer.allowed(URL(string:"http://"+host+"/x")!,brand:brand))
        let signer = "  1. Developer ID Installer: "+names[0]+" (ABC1234567)"
        checkTest(Manufacturer.signer(signer,brand:brand) != nil)
        checkTest(Manufacturer.signer(signer,brand:brand == "HP" ? "Canon" : "HP") == nil)
    }
    checkTest(Manufacturer.driverPayload("Library/Printers/PPDs/Contents/Resources/example.ppd.gz"))
    checkTest(!Manufacturer.driverPayload("Applications/Utilities/Firmware.app"))
    var collection = StyleData()
    var standardFormat = Format()
    standardFormat.mono = true
    standardFormat.perSheet = 2
    let school = PrintStyle(standardFormat,duplex:true,edge:.short,quality:3)
    try collection.insert("School",school)
    var restored = StyleData()
    let saved = try JSONEncoder().encode(collection.entries)
    try restored.merge(saved)
    try restored.merge(saved)
    checkTest(restored.entries.count == 1 && restored.entries[0].style == school)
    restored.defaults["Office"] = restored.entries[0].id
    restored.recent["Office"] = PrintStyle(Format(),duplex:false)
    checkTest(restored.preferred("Office",remember:true) == school)
    checkTest(restored.preferred("Home",remember:true) == nil)
    restored.delete(restored.entries[0].id)
    checkTest(restored.defaults.isEmpty && restored.preferred("Office",remember:false) == nil)
    var bad = school
    bad.perSheet = 0
    let corrupt = try JSONEncoder().encode([collection.entries[0],SavedStyle(name:"Bad",style:bad)])
    checkTest((try? restored.merge(corrupt)) == nil && restored.entries.isEmpty)
    var manual = Format()
    manual.edits.overrides[0] = false
    checkTest(school.applying(to:manual).selection(doc) == [1])
    checkTest(school.applying(to:Format()).selection(doc) == [0,1])
    let feeds = DeviceOption.parse("PageSize/Media Size: *Letter iso_a4_210x297mm 4x6 Custom.WIDTHxHEIGHT\nInputSlot/Source: *Auto Tray1 RearFeed\nOutputBin/Output: *Top Lower")
    checkTest((try? PaperStock.media("A4",feeds)) == "iso_a4_210x297mm")
    checkTest((try? PaperStock.media("Legal",feeds)) == nil)
    checkTest((try? PaperStock.media("A5",[])) == "A5")
    checkTest((try? DeviceOption.arguments(["InputSlot":"Tray1"],from:feeds)) == ["-o","InputSlot=Tray1"])
    checkTest((try? DeviceOption.arguments(["InputSlot":"Lower"],from:feeds)) == nil)
    checkTest(DeviceOption.display("Tray2") == "Tray 2")
    checkTest(DeviceOption.parse("media-source/Source: *tray-1").first?.standard == "tray-1")
    for stock in PaperStock.all {
        for horizontal in [true,false] {
            var layout = Format()
            layout.paper = stock.id
            layout.landscape = horizontal
            layout.perSheet = 2
            checkTest(PrintStyle(layout,duplex:false).valid)
            let sample = PDFDocument(data:layout.render(testDoc)!)!
            let expected = horizontal ? CGSize(width:stock.size.height,height:stock.size.width) : stock.size
            checkTest(sample.pageCount == 1 && sample.page(at:0)!.bounds(for:.mediaBox).size == expected)
        }
    }
    let variable = DeviceOption.parse("PageSize/Size: *Letter Custom.WIDTHxHEIGHT")
    checkTest((try? PaperStock.media("Custom.324x540",variable)) == "Custom.324x540")
    let fixedSizes = DeviceOption.parse("PageSize/Size: *Letter A4")
    checkTest((try? PaperStock.media("Custom.324x540",fixedSizes)) == nil)
    checkTest(PaperStock.find("Custom.0x100") == nil && PaperStock.find("Custom.500x300") == nil)
    checkTest(PaperStock.key("4 × 6 in") == "4x6in")
    var customPaper = Format()
    customPaper.paper = "Custom.324x540"
    checkTest(PDFDocument(data:customPaper.render(testDoc)!)!.page(at:0)!.bounds(for:.mediaBox).size == CGSize(width:324,height:540))
    print("Custom paper validation and rendering passed")
    var tiny = Format()
    tiny.paper = "4x6"
    tiny.margins.left = 2
    tiny.margins.right = 2
    checkTest(tiny.render(testDoc) == nil && !PrintStyle(tiny,duplex:false).valid)
    print("Paper sizes, orientation, tray validation and margin checks passed")
    var geometry = Format()
    geometry.margins = SheetInsets(top:1,bottom:0.5,left:0.25,right:0.75)
    checkTest(geometry.margins.inside(CGRect(x:0,y:0,width:612,height:792)) == CGRect(x:18,y:36,width:540,height:684))
    let customStyle = PrintStyle(geometry,duplex:false)
    let decoded = try JSONDecoder().decode(PrintStyle.self,from:JSONEncoder().encode(customStyle))
    checkTest(decoded.applying(to:Format()).margins == geometry.margins)
    geometry.margins.left = -1
    checkTest(!PrintStyle(geometry,duplex:false).valid)
    geometry = Format()
    geometry.scale = 200
    var clippedPages = [Int]()
    let croppedPDF = geometry.render(testDoc) { clippedPages.append($0) }
    FileHandle.standardError.write(Data("Clipped pages at 200%: \(clippedPages)\n".utf8))
    checkTest(croppedPDF != nil && clippedPages == [2])
    checkTest((try? quickPrintPDF(sample as Data,format:geometry)) == nil)
    geometry.scale = 100
    checkTest((try? quickPrintPDF(sample as Data,format:geometry)) != nil)
    geometry.edits.rotate(1,by:90)
    geometry.edits.move(1,to:0,count:2)
    checkTest(geometry.edits.turns[1] == 90)
    let rotated = PDFDocument(data:geometry.render(testDoc)!)!
    checkTest(!looksBlank(rotated.page(at:0)!) && looksBlank(rotated.page(at:1)!))
    let reapplied = decoded.applying(to:geometry)
    checkTest(reapplied.edits == geometry.edits && reapplied.margins == decoded.margins)
    checkTest(reapplied.selection(testDoc) == [1,0])
    let legacy = try JSONDecoder().decode(PrintStyle.self,from:JSONEncoder().encode(PrintStyle(Format(),duplex:true)))
    checkTest(legacy.applying(to:reapplied).margins == SheetInsets() && legacy.duplex)
    geometry.edits.rotate(1,by:-90)
    checkTest(geometry.edits.turns.isEmpty)
    exit(0)
}
let app = App()
let application = NSApplication.shared
application.delegate = app
application.run()

