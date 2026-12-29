import SwiftUI
import PDFKit
import Vision

final class ScanResolver:NSObject,NetServiceDelegate {
    private var pending = [NetService]()
    var resolved:(String,String)->Void = { _,_ in }
    func find(_ name:String,type:String) {
        guard type != "_scanner._tcp", !pending.contains(where:{ $0.name == name && $0.type == type+"." }) else { return }
        let service = NetService(domain:"local.",type:type+".",name:name)
        pending.append(service)
        service.delegate = self
        service.resolve(withTimeout:5)
    }
    func netServiceDidResolveAddress(_ sender:NetService) {
        guard let host = sender.hostName?.trimmingCharacters(in:CharacterSet(charactersIn:".")),ScanLink.local(host),sender.port > 0 else { return }
        let scheme = sender.type.hasPrefix("_uscans") ? "https" : "http"
        let resource = sender.txtRecordData().flatMap { NetService.dictionary(fromTXTRecord:$0)["rs"] }.flatMap { String(data:$0,encoding:.utf8) } ?? "eSCL"
        resolved(sender.name,"\(scheme)://\(host):\(sender.port)/"+resource.trimmingCharacters(in:CharacterSet(charactersIn:"/")))
    }
}

@MainActor final class DirectScanner:ObservableObject {
    @Published var address = UserDefaults.standard.string(forKey:"scanAddress") ?? ""
    @Published var method = UserDefaults.standard.string(forKey:"scanMethod") ?? "Auto"
    @Published var profile:ScanProfile?
    @Published var dpi = 300
    @Published var color = "RGB24"
    @Published var message = ""
    @Published var busy = false
    private var work:Task<Void,Never>?
    @Published var vendor:VendorScan?
    @Published var matches:[VendorScan] = []
    @Published var vendorDPI:[Int] = []
    @Published var vendorModes:[String] = []
    @Published var searching = false
    private var discovery:Task<Void,Never>?
    func discover() {
        guard !searching, !busy else { return }
        searching = true
        discovery = Task {
            defer { searching = false }
            do {
                let found = try await VendorScan.discover()
                try Task.checkCancellation()
                matches = found
                if found.isEmpty && profile == nil && vendor == nil && !busy {
                    message = "No Epson or Canon scanner replied. Enter the printer’s IP address to try directly."
                }
            } catch {
                if !Task.isCancelled && !busy { message = error.localizedDescription }
            }
        }
    }
    private func use(_ item:VendorScan) async throws {
        let text = try await item.options()
        try Task.checkCancellation()
        let lines = text.components(separatedBy:.newlines)
        let resolutions = lines.first(where:{$0.contains("--resolution ")}) ?? ""
        let modes = lines.first(where:{$0.contains("--mode ")}) ?? ""
        vendorDPI = [0]+[75,100,150,200,300,400,600].filter { n in
            resolutions.split(whereSeparator:{!$0.isNumber}).contains(Substring(String(n)))
        }
        vendorModes = ["Default"]+(modes.contains("Color") ? ["RGB24"] : [])+(modes.contains("Gray") ? ["Grayscale8"] : [])
        let prefs = UserDefaults.standard
        let saved = prefs.integer(forKey:"dpi."+item.id)
        dpi = vendorDPI.contains(saved) ? saved : 0
        let last = prefs.string(forKey:"color."+item.id) ?? ""
        color = vendorModes.contains(last) ? last : "Default"
        vendor = item
        if !item.host.isEmpty { address = item.host }
        prefs.set(address,forKey:"scanAddress")
        prefs.set(item.family,forKey:"scanMethod")
        prefs.set(item.device,forKey:"lastScanDevice")
        message = ""
    }
    func pick(_ item:VendorScan) {
        guard !busy else { return }
        discovery?.cancel()
        busy = true
        message = "Connecting…"
        work = Task {
            defer { busy = false }
            do { try await use(item) }
            catch { message = Task.isCancelled ? "" : error.localizedDescription }
        }
    }
    private func manufacturer(_ input:String,_ mode:String) async throws {
        let host = try ScanLink.address(input,wsd:false).url.host!
        if mode != "Canon" {
            for backend in ["epsonds","epson2"] {
                try Task.checkCancellation()
                do {
                    try await use(VendorScan(device:backend+":net:"+host,name:"Epson · "+host,host:host))
                    return
                } catch { if Task.isCancelled { throw CancellationError() } }
            }
        }
        if mode != "Epson" {
            let found = try await VendorScan.discover(host)
            if let item = found.first(where:{$0.family == "Canon"}) { try await use(item); return }
        }
        throw ScanIssue("No compatible scanner replied. Check the IP address and close other scanning apps.")
    }
    func connect() {
        guard !busy else { return }
        busy = true
        discovery?.cancel()
        vendor = nil
        profile = nil
        message = "Checking scanner…"
        let input = address, mode = method
        work = Task {
            defer { busy = false }
            if mode == "Epson" || mode == "Canon" {
                do { try await manufacturer(input,mode) }
                catch { message = Task.isCancelled ? "" : error.localizedDescription }
                return
            }
            for isWSD in (mode == "Auto" ? [false,true] : [mode == "WSD"]) {
                do {
                    var endpoint = try ScanLink.address(input,wsd:isWSD)
                    if isWSD && endpoint.url.path.lowercased().contains("/escl"), let host = endpoint.url.host { endpoint = try ScanLink.address(host,wsd:true) }
                    if isWSD && endpoint.url.path == "/" {
                        message = "Looking for WSD scanning…"
                        if let resolved = try? await endpoint.resolveWSD() { endpoint = resolved }
                    }
                    try Task.checkCancellation()
                    let p = try await endpoint.inspect()
                    try Task.checkCancellation()
                    let settings = UserDefaults.standard
                    settings.set(input,forKey:"scanAddress")
                    settings.set(mode,forKey:"scanMethod")
                    let stored = settings.integer(forKey:"dpi."+endpoint.id)
                    dpi = p.resolutions.contains(stored) ? stored : (p.resolutions.contains(300) ? 300 : p.resolutions[0])
                    let previous = settings.string(forKey:"color."+endpoint.id) ?? ""
                    color = p.colors.contains(previous) ? previous : p.colors[0]
                    profile = p
                    message = ""
                    return
                } catch {
                    if Task.isCancelled { message = ""; return }
                    message = error is ScanIssue ? error.localizedDescription : "No response. Check the address and enable WSD scanning or AirScan on the printer."
                }
            }
            if mode == "Auto" && !Task.isCancelled {
                message = "Checking Epson and Canon scanning…"
                do { try await manufacturer(input,mode) }
                catch { message = Task.isCancelled ? "" : error.localizedDescription }
            }
        }
    }
    func cancel() { work?.cancel() }
    func capture(_ model:Studio) {
        guard !busy else { return }
        if let item = vendor {
            busy = true
            message = "Scanning…"
            work = Task {
                defer { busy = false }
                do {
                    let bytes = try await item.image(dpi:dpi,color:color)
                    try Task.checkCancellation()
                    guard let src = CGImageSourceCreateWithData(bytes as CFData,nil), CGImageSourceGetCount(src)>0 else { throw ScanIssue("Scanner did not return a readable image.") }
                    let file = model.folder.appendingPathComponent("Scan-"+UUID().uuidString+".tiff")
                    try bytes.write(to:file,options:.withoutOverwriting)
                    try model.stage(file)
                    UserDefaults.standard.set(dpi,forKey:"dpi."+item.id)
                    UserDefaults.standard.set(color,forKey:"color."+item.id)
                    message = ""
                } catch { message = Task.isCancelled ? "" : error.localizedDescription }
            }
            return
        }
        guard let p = profile else { return }
        busy = true
        message = "Scanning…"
        let resolution = dpi, mode = color
        work = Task {
            defer { busy = false }
            do {
                let data = try await p.scan(resolution,mode)
                try Task.checkCancellation()
                let suffix:String
                if data.starts(with:Data("%PDF".utf8)) { suffix = "pdf" }
                else if let image = CGImageSourceCreateWithData(data as CFData,nil), CGImageSourceGetCount(image)>0 {
                    suffix = data.starts(with:[0x89,0x50]) ? "png" : data.starts(with:[0xff,0xd8]) ? "jpg" : "tiff"
                } else { throw ScanIssue("No readable scan received. Try a different mode.") }
                let url = model.folder.appendingPathComponent("Scan-"+UUID().uuidString+"."+suffix)
                try data.write(to:url,options:.withoutOverwriting)
                try model.stage(url)
                UserDefaults.standard.set(resolution,forKey:"dpi."+p.link.id)
                UserDefaults.standard.set(mode,forKey:"color."+p.link.id)
                message = ""
            } catch { message = Task.isCancelled ? "" : error.localizedDescription }
        }
    }
}

struct NetworkPanel:View {
    @ObservedObject var model:Studio
    @ObservedObject var direct:DirectScanner
    private func sourceAddress(_ printer:Printer) -> String? {
        if let host = URL(string:printer.address)?.host, ScanLink.local(host) { return host }
        let matches = model.resolved.filter { Studio.matches(printer,$0.key) }
        return matches.count == 1 ? matches.first?.value : nil
    }
    @ViewBuilder private func options(_ profile:ScanProfile) -> some View {
        let source = profile.feeder ? "Feeder" : "Flatbed"
        let host = profile.link.url.host ?? ""
        Text([host,profile.link.kind,source].joined(separator:" · ")).foregroundStyle(.secondary)
                Picker("Resolution",selection:$direct.dpi) {
                    ForEach(profile.resolutions,id:\.self) { Text("\($0) dpi").tag($0) }
                }.disabled(direct.busy)
                Picker("Color",selection:$direct.color) {
                    ForEach(profile.colors,id:\.self) { Text($0 == "RGB24" ? "Color" : $0 == "Grayscale8" ? "Grayscale" : "Black & white").tag($0) }
                }.disabled(direct.busy)

    }
    @ViewBuilder private func vendorOptions(_ item:VendorScan) -> some View {
        Text(item.name).foregroundStyle(.secondary)
        if direct.vendorDPI.count > 1 {
            Picker("Resolution",selection:$direct.dpi) {
                ForEach(direct.vendorDPI,id:\.self) { n in Text(n == 0 ? "Scanner default" : "\(n) dpi").tag(n) }
            }.disabled(direct.busy)
        }
        if direct.vendorModes.count > 1 {
            Picker("Color",selection:$direct.color) {
                ForEach(direct.vendorModes,id:\.self) { m in Text(m == "Default" ? "Scanner default" : m == "RGB24" ? "Color" : "Grayscale").tag(m) }
            }.disabled(direct.busy)
        }
    }
    @ViewBuilder private var setup:some View {
        if direct.searching { ProgressView("Finding Epson and Canon scanners…").controlSize(.small) }
        ForEach(direct.matches) { item in
            Button { direct.pick(item) } label: {
                Label(item.name+"  "+item.host,systemImage:"scanner").frame(maxWidth:.infinity,alignment:.leading)
            }.disabled(direct.busy)
        }
        Button("Find Epson or Canon Scanners",systemImage:"arrow.clockwise") { direct.discover() }.disabled(direct.busy || direct.searching)
        if !model.resolved.isEmpty || !model.queues.isEmpty {
                    Menu("Choose a printer") {
                        ForEach(model.resolved.keys.sorted(),id:\.self) { label in
                            Button(label) { direct.address = model.resolved[label] ?? ""; direct.method = "Auto"; direct.connect() }
                        }
                        ForEach(model.queues) { p in
                            let address = sourceAddress(p)
                            Button(p.name+(address == nil ? " · Enter IP below" : "")) {
                                direct.address = address ?? ""
                                direct.method = "Auto"
                                direct.connect()
                            }.disabled(address == nil)
                        }
                    }.disabled(direct.busy)
                }
                TextField("Printer IP or scanner URL",text:$direct.address).textFieldStyle(.roundedBorder).disabled(direct.busy)
                Picker("Method",selection:$direct.method) {
                    ForEach(["Auto","Epson","Canon","WSD","AirScan"],id:\.self) { Text($0).tag($0) }
                }.disabled(direct.busy)
                Text("Use the printer’s home Wi-Fi address. Epson and Canon modes work independently of AirScan on supported models.").font(.callout).foregroundStyle(.secondary)
            
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Network scanner").font(.title2.weight(.semibold))
            if let item = direct.vendor { vendorOptions(item) }
            else if let profile = direct.profile {
                options(profile)
            } else { setup }
            if !direct.message.isEmpty { Text(direct.message).fixedSize(horizontal:false,vertical:true) }
            HStack {
                if direct.busy {
                    ProgressView().controlSize(.small)
                    Spacer()
                    Button("Cancel") { direct.cancel() }
                } else if direct.profile != nil || direct.vendor != nil {
                    Button("Change Scanner") { direct.profile = nil; direct.vendor = nil; direct.message = ""; direct.method = "Auto" }
                    Spacer()
                    Button("Scan") { direct.capture(model) }.buttonStyle(.borderedProminent)
                } else {
                    Spacer()
                    Button("Connect") { direct.connect() }.buttonStyle(.borderedProminent).disabled(direct.address.isEmpty)
                }
            }
        }.padding(24).frame(width:400).glassPanel()
        .onAppear {
            guard direct.vendor == nil, direct.profile == nil, !direct.busy, direct.message.isEmpty else { return }
            if direct.address.isEmpty {
                let hosts = Set(model.queues.compactMap(sourceAddress))
                if hosts.count == 1 { direct.address = hosts.first ?? "" }
            }
            if !direct.address.isEmpty { direct.connect() } else { direct.discover() }
        }
    }
}

final class CropPDF:PDFView {
    var startPoint:NSPoint?
    var box = NSView()
    var commit:(CGRect)->Void = { _ in }
    override func hitTest(_ point:NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event:NSEvent) {
        startPoint = convert(event.locationInWindow,from:nil)
        box.wantsLayer = true
        box.layer?.borderWidth = 2
        box.layer?.borderColor = NSColor.controlAccentColor.cgColor
        box.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        box.frame = .zero
        addSubview(box)
    }
    override func mouseDragged(with event:NSEvent) {
        guard let a = startPoint else { return }
        let b = convert(event.locationInWindow,from:nil)
        box.frame = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
    }
    override func mouseUp(with event:NSEvent) {
        defer { box.removeFromSuperview(); startPoint = nil }
        guard let page = document?.page(at:0) else { return }
        let rect = convert(box.frame,to:page).intersection(page.bounds(for:.cropBox))
        if rect.width > 8 && rect.height > 8 { commit(rect) }
    }
}
struct CropView:NSViewRepresentable {
    let item:Sheet
    let commit:(CGRect)->Void
    func makeNSView(context:Context) -> CropPDF {
        let view = CropPDF()
        view.commit = commit
        view.displayBox = .cropBox
        let doc = PDFDocument()
        doc.insert(item.output(),at:0)
        view.document = doc
        view.autoScales = true
        return view
    }
    func updateNSView(_ view:CropPDF,context:Context) {}
}

struct PendingView:View {
    @ObservedObject var model:Studio
    @State private var cropping = false
    @State private var orienting = false
    var body:some View {
        if let item = model.pending.first {
            VStack {
                if cropping {
                    Text("Drag over the area to keep.").foregroundStyle(.secondary)
                    CropView(item:item) { rect in model.pending[0].crop = rect; cropping = false }
                } else {
                    Review(sheet:item).id("\(item.id)-\(item.angle)-\(String(describing:item.crop))")
                }
                HStack {
                    Button(cropping ? "Cancel Crop" : "Crop") { cropping.toggle() }
                    if item.crop != nil { Button("Reset Crop") { model.pending[0].crop = nil; cropping = false } }
                    Button("Rotate") { model.pending[0].angle = (item.angle+90)%360; cropping = false }
                    Button("Auto Rotate") {
                        cropping = false
                        orienting = true
                        let thumb = item.output().thumbnail(of:NSSize(width:850,height:850),for:.cropBox)
                        guard let image = thumb.cgImage(forProposedRect:nil,context:nil,hints:nil) else { orienting = false; return }
                        Task {
                            let turn = await Task.detached {
                                var best = 0, score = 0
                                for (index,orientation) in [CGImagePropertyOrientation.up,.right,.down,.left].enumerated() {
                                    let request = VNRecognizeTextRequest()
                                    request.recognitionLevel = .fast
                                    try? VNImageRequestHandler(cgImage:image,orientation:orientation,options:[:]).perform([request])
                                    let count = (request.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.6 }.reduce(0) { $0+$1.string.count }
                                    if count > score+4 { score = count; best = index*90 }
                                }
                                return best
                            }.value
                            if model.pending.first?.id == item.id { model.pending[0].angle = (item.angle+turn)%360 }
                            orienting = false
                        }
                    }
                    Spacer()
                    if model.pending.count == 1 {
                        Button("Rescan") { model.pending.removeFirst(); cropping = false; model.scanning = true }
                    }
                    Button("Discard") { model.pending.removeFirst(); cropping = false }
                    Button(model.pending.count > 1 ? "Add Page (\(model.pending.count) left)" : "Add Page") {
                        model.accept()
                    }.buttonStyle(.borderedProminent).disabled(cropping)
                }.disabled(orienting).padding(14).glassPanel(18).padding(12)
            }
        }
    }
}
