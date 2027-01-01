import Darwin
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Network
import ServiceManagement

// Monotonic offsets only. Never retain a window, PDF, printer or file name.
struct PreviewTimes {
    var start = ProcessInfo.processInfo.systemUptime
    var panel = 0
    var transfer = 0
    var parsed = 0
    var preview = 0
    var discovery:Int?
    func elapsed(_ now:TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        max(0,Int(((now-start)*1000).rounded()))
    }
}
final class PreviewStats:ObservableObject {
    static let shared = PreviewStats()
    @Published private(set) var last:PreviewTimes?
    private var pendingDiscovery:[TimeInterval:Int] = [:]
    func record(_ sample:PreviewTimes) {
        guard sample.start > (last?.start ?? -1) else { return }
        var completed = sample
        if let elapsed = pendingDiscovery[sample.start] {
            completed.discovery = elapsed
        }
        pendingDiscovery = pendingDiscovery.filter { $0.key > sample.start }
        last = completed
    }
    func recordDiscovery(start:TimeInterval,elapsed:Int) {
        if var completed = last, completed.start == start {
            completed.discovery = elapsed
            last = completed
        } else if start > (last?.start ?? -1) {
            pendingDiscovery[start] = elapsed
            // Bound entries from windows closed before their first preview.
            if pendingDiscovery.count > 4, let oldest = pendingDiscovery.keys.min() {
                pendingDiscovery.removeValue(forKey:oldest)
            }
        }
    }
}

final class Receiver {
    var data = Data()
    private let clock = PreviewTimes()
    private var shown = 0
    var panel:NSWindow?
    let fd:Int32
    // Acknowledged jobs must survive short bursts. Waiting jobs hold only
    // their descriptors until a reader is available, never a PDF buffer.
    static let readers:OperationQueue = {
        let queue = OperationQueue()
        queue.name = "SimplePrint.receive"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4
        return queue
    }()
    private static let capacity = DispatchSemaphore(value:16)
    private static let overflowNotice = DispatchSemaphore(value:1)
    init(_ fd:Int32) { self.fd = fd }
    func start(discover: @escaping @Sendable () -> [Printer] = { livePrinters() }) {
        guard Self.capacity.wait(timeout:.now()) == .success else {
            close(fd)
            if Self.overflowNotice.wait(timeout:.now()) == .success {
                DispatchQueue.main.async {
                    defer { Receiver.overflowNotice.signal() }
                    app.alert("SimplePrint’s queue is full. Check your open previews and resend any missing documents after the transfers finish.")
                }
            }
            return
        }
        Self.readers.addOperation { [self] in
            // Only keep the process responsive while receiving this job.
            let activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"Receive a print job")
            defer {
                close(fd)
                Self.capacity.signal()
                DispatchQueue.main.async { ProcessInfo.processInfo.endActivity(activity) }
            }
            _ = fcntl(fd,F_SETFL,0)
            var timeout = timeval(tv_sec:30,tv_usec:0)
            _ = setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
            var buffer = [UInt8](repeating:0,count:65536)
            var lookup:Task<[Printer],Never>?
            while true {
                let count = buffer.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress,$0.count) }
                if count < 0 && errno == EINTR { continue }
                if count == 0 { break }
                guard count > 0, data.count + count <= 128*1024*1024 else {
                    DispatchQueue.main.async { [self] in
                        panel?.close()
                        app.alert("Couldn’t receive the document. Check the connection and the 128 MB limit.")
                    }
                    return
                }
                buffer.withUnsafeBufferPointer { data.append($0.baseAddress!,count:count) }
                if lookup == nil && data.starts(with:Data("%PDF-".utf8)) {
                    DispatchQueue.main.async { [self] in
                        panel = app.beginJob()
                        shown = clock.elapsed()
                    }
                    // Overlap printer lookup with window setup and the remaining transfer.
                    lookup = Task.detached(priority:.userInitiated) { discover() }
                }
            }
            guard !data.isEmpty else { return }
            let received = clock.elapsed()
            // Finish validation here, then hand sole use of the PDF to the UI.
            let discovery = lookup
            let document = discovery != nil ? PDFDocument(data:data) : nil
            let valid = document.map { !$0.isLocked && $0.pageCount > 0 } ?? false
            let parsed = clock.elapsed()
            DispatchQueue.main.async { [self] in
                guard valid, let doc = document else {
                    panel?.close()
                    app.alert("SimplePrint needs an unlocked PDF. Check your source document.")
                    return
                }
                guard let panel, panel.isVisible, let discovery else { return }
                var sample = clock
                sample.panel = shown
                sample.transfer = received
                sample.parsed = parsed
                app.show(doc,data,in:panel,discovery:discovery,times:sample)
            }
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
    var listener:JobChannel?
    var windows = [NSWindow]()
    var prefs:NSWindow?
    var standby:NSWindow?
    var receiverStatus:String {
        listener != nil && PrintSocket.loaded ? "Listening" : "Unavailable"
    }
    func startReceiver() throws {
        guard installed() else { return }
        if listener == nil { listener = try JobChannel() }
        try PrintSocket.install()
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
        let printing = CommandLine.arguments.contains("--print-job")
        do {
            if printing {
                // The active launch agent already owns the TCP listener.
                listener = try JobChannel()
            } else {
                try startReceiver()
            }
        } catch { alert(error.localizedDescription) }
        if !printing { warmPreview() }
        UpdateCenter.shared.schedule()
        DispatchQueue.main.asyncAfter(deadline:.now() + (printing ? 5 : 0)) { ScanHelper.refresh(open:false) }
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
        if printing {
            DispatchQueue.main.asyncAfter(deadline:.now()+6) {
                try? updateQueue(allowPrompt:false)
            }
            return
        }
        let exists = installed()
        if exists {
            do { try updateQueue(allowPrompt:!login) }
            catch { NSLog("SimplePrint printer update pending") }
        }
        if !exists || (!login && !CommandLine.arguments.contains("--print-job")) { settings() }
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
        // The first frame needs neither a SwiftUI tree nor a PDF renderer.
        let shell = NSView()
        let label = NSTextField(labelWithString:"Receiving document…")
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        shell.addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo:shell.centerXAnchor),
                                     label.centerYAnchor.constraint(equalTo:shell.centerYAnchor)])
        w.contentView = shell
        w.contentMinSize = NSSize(width:740,height:510)
        w.setContentSize(NSSize(width:960,height:650))
        w.animationBehavior = .none

        return w
    }
    func beginJob() -> NSWindow {
        let w = standby ?? prepareJob()
        standby = nil
        w.isExcludedFromWindowsMenu = false
        w.collectionBehavior.remove(.ignoresCycle)
        present(w)
        return w
    }
    func warmPreview() {
        guard standby == nil, UserDefaults.standard.object(forKey:"instantPreview") as? Bool != false else { return }
        let spare = prepareJob()
        spare.isExcludedFromWindowsMenu = true
        spare.collectionBehavior.insert(.ignoresCycle)
        standby = spare
        DispatchQueue.main.asyncAfter(deadline:.now()+60) { [weak self,weak spare] in
            guard let self, let spare, self.standby === spare else { return }
            self.discardStandby()
        }
    }
    func discardStandby() {
        guard let spare = standby else { return }
        standby = nil
        windows.removeAll { $0 === spare }
        spare.delegate = nil
        spare.contentView = nil
        spare.close()
    }
    func show(_ doc:PDFDocument,_ bytes:Data,in w:NSWindow,discovery:Task<[Printer],Never>,times:PreviewTimes) {
        w.contentView = NSHostingView(rootView:Job(source:doc,bytes:bytes,discovery:discovery,times:times,close:{ [weak w] in w?.close() }))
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
        else if w !== standby {
            DispatchQueue.main.async { [weak self,weak w] in
                w?.contentView = nil
                self?.warmPreview()
            }
        }
        windows.removeAll { $0 === w }
    }
    func present(_ w:NSWindow) {
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func alert(_ message:String) {
        let a = NSAlert()
        a.messageText = "SimplePrint"
        a.informativeText = message
        NSApp.activate(ignoringOtherApps:true)
        a.runModal()
    }
}
if CommandLine.arguments.contains("--socket-agent") {
    exit(PrintSocket.serve(agent:true))
}
if CommandLine.arguments.contains("--standalone-receiver") {
    exit(PrintSocket.serve(agent:false))
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--verify-update" {
    try PackageCheck.verifyBuild(CommandLine.arguments[2],version:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as! String)
    exit(0)
}
if CommandLine.arguments.contains("--test") {
    let legacyQueue = VirtualQueue("device for SimplePrint: " + legacyURI + "\n")
    let currentQueue = VirtualQueue("SimplePrint : " + uri + "\n")
    checkTest(uri == "socket://127.0.0.1:49371/?waiteof=false&snmp=false")
    checkTest(legacyQueue == .legacy && currentQueue == .optimized)
    let migration = ["-p","SimplePrint","-v",uri]
    checkTest(legacyQueue.changes(definitionPath:nil) == migration)
    checkTest(currentQueue.changes(definitionPath:nil) == nil)
    for state in [legacyQueue,currentQueue] {
        checkTest(state.changes(definitionPath:"test.ppd") == migration + ["-P","test.ppd"])
    }
    for address in ["","ipp://printer.local",uri+"&other=true","socket://127.0.0.1:49372/?waiteof=false"] {
        checkTest(VirtualQueue(address).changes(definitionPath:"test.ppd") == nil)
    }
    print("Virtual queue migration and repeat update tests passed")
    let usb = Printer(id:"EPSON_ET_2850_Series",options:["printer-info":"Office Printer (USB)","device-uri":"usb://EPSON","printer-state":"3"],standard:true)
    let lan = Printer(id:"Office_Printer",options:["printer-info":"Office Printer (WIRELESS)","device-uri":"dnssd://EPSON","printer-state-reasons":"marker-supply-low-warning"],standard:false)
    func checkTest(_ condition:Bool,line:Int = #line) {
        guard condition else {
            FileHandle.standardError.write(Data("Test failed in main.swift line \(line)\n".utf8))
            exit(1)
        }
    }
    checkTest(CopyCount.parse(" 12 ") == 12 && CopyCount.parse("100") == 0)
    checkTest(CopyCount.step("100",by:-1) == 99 && CopyCount.step("",by:1) == 1)
    checkTest(CopyCount.step("1",by:-1) == 1 && CopyCount.step("99",by:1) == 99)
    let backups = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("SimplePrint/Backups")
    checkTest(App.legacyCopy(backups.appendingPathComponent(UUID().uuidString+"/SimplePrint.app")))
    checkTest(!App.legacyCopy(backups.appendingPathComponent("Other/SimplePrint.app")))
    checkTest(!App.legacyCopy(URL(fileURLWithPath:"/Applications/SimplePrint.app")))
    checkTest(usb.name == "Office Printer (USB)" && usb.connection == "USB" && usb.status == "Idle")
    checkTest(lan.name == "Office Printer (WIRELESS)" && lan.connection == "Network" && lan.status == "Low ink or toner")
    checkTest(Printer(id:"alias",options:["device-uri":uri],standard:false).virtual)
    checkTest(Printer(id:"simpleprint",options:[:],standard:false).virtual)
    checkTest(pageRanges([5,0,1,3,4]) == "1-2, 4-6")
    checkTest(pageRanges([]).isEmpty && pageRanges([2]) == "3")
    checkTest(scalePercent("85%") == 85 && scalePercent(" 200 ") == 200)
    checkTest(scalePercent("9") == nil && scalePercent("201%") == nil && scalePercent("85%%") == nil)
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
    let missingCable = Printer(id:black.id,options:black.options.merging(["simpleprint-usb":"missing"]){$1},standard:false)
    checkTest(missingCable.availableRoute([missingCable,networkQueue],selected:black.id).id == networkQueue.id)
    checkTest(black.availableRoute([black,networkQueue],selected:black.id).id == black.id)
    checkTest(missingCable.availableRoute([missingCable],selected:black.id).id == black.id)
    checkTest(missingCable.stateLabel == "Offline")
    checkTest(black.levels.map(\.value) == [nil,12,nil] && black.low)
    let constrained = black.supported(PrintStyle(Format(),duplex:true))
    checkTest(constrained.mono && !constrained.duplex)
    let inkDriver = JobDriver(report:"EPIJ_Ink_/Ink: *0 1\nColorModel/Color: *Gray sRGB\nInputSlot/Tray: *Auto Rear")
    checkTest(inkDriver.colorArguments(mono:false) == ["-o","print-color-mode=color","-o","EPIJ_Ink_=1","-o","ColorModel=sRGB"])
    checkTest(inkDriver.colorArguments(mono:true).contains("EPIJ_Ink_=0"))
    checkTest(inkDriver.options.count == 1)
    for (line,expected) in [("Ink/Ink: *MONO COLOR","Ink=COLOR"),("CNIJGrayScale/Gray: *1 0","CNIJGrayScale=0"),("HPColorMode: *GrayscalePrint ColorPrint","HPColorMode=ColorPrint"),("BRMonoColor: *Mono FullColor","BRMonoColor=FullColor"),("ColorModel: *Gray CMYK","ColorModel=CMYK")] {
        checkTest(JobDriver(report:line).colorArguments(mono:false).contains(expected))
    }
    checkTest(JobDriver(report:"ColorModel: *Gray\nInk: *Photo Matte").colorArguments(mono:false) == ["-o","print-color-mode=color"])
    checkTest(JobDriver(report:"").colorArguments(mono:true).contains("ColorModel=Gray"))
    print("Per-job driver color overrides passed")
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
    var sampleTimes = PreviewTimes(start:100)
    checkTest(sampleTimes.elapsed(100.125) == 125 && sampleTimes.elapsed(99) == 0)
    let stats = PreviewStats()
    sampleTimes.preview = 125
    stats.recordDiscovery(start:101,elapsed:190)
    stats.recordDiscovery(start:100,elapsed:180)
    stats.record(sampleTimes)
    stats.record(PreviewTimes(start:99))
    stats.record(PreviewTimes(start:100))
    checkTest(stats.last?.preview == 125 && stats.last?.discovery == 180)
    stats.recordDiscovery(start:99,elapsed:999)
    stats.record(PreviewTimes(start:101))
    checkTest(stats.last?.discovery == 190)
    stats.record(PreviewTimes(start:102))
    checkTest(stats.last?.discovery == nil)
    let laterStats = PreviewStats()
    var laterSample = PreviewTimes(start:200)
    laterSample.preview = 300
    laterStats.record(laterSample)
    laterStats.recordDiscovery(start:200,elapsed:240)
    checkTest(laterStats.last?.discovery == 240)
    print("Preview and asynchronous printer-discovery timing passed")
    let testDoc = PDFDocument(data:sample as Data)!
    checkTest(looksBlank(testDoc.page(at:0)!))
    checkTest(!looksBlank(testDoc.page(at:1)!))
    checkTest(Format().unchanged(testDoc) && !plan.unchanged(testDoc))
    var wide = Format()
    wide.landscape = true
    let wideDoc = PDFDocument(data:wide.render(testDoc)!)!
    checkTest(wide.unchanged(wideDoc) && !wide.unchanged(testDoc))
    wide.scale = 90
    checkTest(!wide.unchanged(wideDoc))
    let gaps = Printer(id:"test",options:["marker-names":"K, C, M","marker-levels":" , 0, 83","printer-state-reasons":"toner-empty-error"],standard:false)
    checkTest(gaps.supplies == "C 0% · M 83%" && gaps.status == "Replace ink or toner")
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
    let serviceProfile = DriverProfile(ppd:"""
    *cupsFilter: "application/vnd.cups-command 0 commandtoescp"
    *cupsCommands: "Clean PrintSelfTestPage ReportLevels Unknown"
    *EPIJ_Silt 2/On: ""
    *EPIJ_Silt 1/Off: ""
    *EPIJ_Qual 303/Standard: ""
    *EPIJ_Qual 307/High: ""
    *EPIJ_Bdls 0/Off: ""
    *EPIJ_Bdls 1/On: ""
    *EPIJ_Medi 0/Plain Paper: ""
    *EPIJ_Medi 93/Glossy: ""
    """)
    checkTest(serviceProfile.actions.count == 3)
    checkTest(ServiceAction.clean.command == "#CUPS-COMMAND\nClean all\n")
    checkTest(DriverProfile(ppd:"*cupsCommands: Clean").actions.isEmpty)
    let quietLine = "EPIJ_Silt/Quiet Mode: *0 1 2"
    checkTest(DeviceOption.parse(quietLine).isEmpty)
    let mapped = DeviceOption.parse(quietLine+"\nEPIJ_Qual/Print Quality: *303 307\nEPIJ_Bdls/Borderless: *0 1\nEPIJ_Medi/Media: *0 93\nDuplex/Binding: *None DuplexTumble DuplexNoTumble",profile:serviceProfile)
    checkTest(mapped.first(where:{$0.title == "Quiet Mode"})?.values == ["1","2"])
    checkTest(mapped.first(where:{$0.title == "Paper type"})?.name("93") == "Glossy")
    checkTest(mapped.first(where:{$0.title == "Borderless"})?.name("1") == "On")
    checkTest(DeviceOption.qualityArgs(5,mapped).last == "EPIJ_Qual=307")
    checkTest(DeviceOption.sidesArgs("two-sided-long-edge",mapped).last == "Duplex=DuplexNoTumble")
    checkTest(DeviceOption.parse("QuietMode/Quiet: *False True").count == 1)
    checkTest(Printer(id:"Unit",options:["device-uri":"usb://Example","printer-state":"4"],standard:false).serviceReady == false)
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
#if STUDIO_SHOTS
application.setActivationPolicy(.accessory)
application.appearance = NSAppearance(named:.aqua)
application.finishLaunching()
UserDefaults.standard.register(defaults:["printer":"Studio_Printer"])
let samplePDF = StudioShots.document()
let demoWindow = app.beginJob()
app.show(samplePDF,samplePDF.dataRepresentation()!,in:demoWindow,discovery:Task {
    [Printer(id:"Studio_Printer",options:["printer-info":"Studio Printer","device-uri":"ipp://studio.local","printer-state":"3","printer-is-accepting-jobs":"true"],standard:true)]
},times:PreviewTimes())
DispatchQueue.main.asyncAfter(deadline:.now()+1.5) {
    StudioShots.save(demoWindow,CommandLine.arguments.contains("--edit") ? "print" : "destination")
    exit(0)
}
application.run()
exit(1)
#endif
if CommandLine.arguments.contains("--preview-test"), ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" {
    application.setActivationPolicy(.accessory)
    application.finishLaunching()
    let pdf = PDFDocument()
    pdf.insert(PDFPage(),at:0)
    guard let bytes = pdf.dataRepresentation() else { exit(1) }
    func waitUntil(_ condition:()->Bool) {
        let limit = Date().addingTimeInterval(15)
        while !condition() && Date() < limit {
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
        }
        if !condition() { print("Preview test timed out"); exit(1) }
    }
    // Repeat after releasing standby to simulate the one-minute expiry.
    for (index,warm) in [false,true,false,false].enumerated() {
        // The last run queues a real preview behind four unfinished streams.
        let burst = index == 3
        let blockers = (0..<(burst ? 4 : 0)).map { _ in Pipe() }
        for blocker in blockers {
            Receiver(dup(blocker.fileHandleForReading.fileDescriptor)).start()
        }
        if burst {
            waitUntil { Receiver.readers.operations.filter { $0.isExecuting }.count == 4 }
        }
        if warm { app.warmPreview() }
        let spare = app.standby
        guard (spare != nil) == warm else { exit(1) }
        let started = ProcessInfo.processInfo.systemUptime
        let pipe = Pipe()
        let receiver = Receiver(dup(pipe.fileHandleForReading.fileDescriptor))
        let lookupStarted = DispatchSemaphore(value:0)
        receiver.start {
            lookupStarted.signal()
            return livePrinters()
        }
        pipe.fileHandleForWriting.write(bytes.prefix(2))
        pipe.fileHandleForWriting.write(Data(bytes.dropFirst(2).prefix(3)))
        if burst {
            guard Receiver.readers.operationCount == 5 else {
                print("Fifth job was dropped while four transfers were active")
                exit(1)
            }
            for blocker in blockers { blocker.fileHandleForWriting.closeFile() }
        }
        // Deliberately keep the main run loop idle until lookup starts.
        guard lookupStarted.wait(timeout:.now()+5) == .success else {
            print("Printer lookup waited for the window or the rest of the PDF")
            exit(1)
        }
        waitUntil { receiver.panel?.isVisible == true }
        if warm && receiver.panel !== spare { exit(1) }
        pipe.fileHandleForWriting.write(Data(bytes.dropFirst(5)))
        pipe.fileHandleForWriting.closeFile()
        waitUntil { (PreviewStats.shared.last?.start ?? 0) >= started }
        waitUntil { PreviewStats.shared.last?.discovery != nil }
        let t = PreviewStats.shared.last!
        if burst { print("Queued fifth job reached preview after four active transfers") }
        print("Preview sample warm=\(warm) window=\(t.panel)ms ready=\(t.preview)ms printers=\(t.discovery!)ms")
        receiver.panel?.close()
        waitUntil { receiver.panel?.contentView == nil && app.standby != nil }
        app.discardStandby()
        guard app.windows.isEmpty else { exit(1) }
    }
    print("Progressive preview and idle window cleanup passed")
    exit(0)
}
application.delegate = app
application.run()
