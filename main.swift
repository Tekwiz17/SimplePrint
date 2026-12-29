import SwiftUI
import UniformTypeIdentifiers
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
    var supplies:String {
        let names = (options["marker-names"] ?? "").components(separatedBy:",")
        return (options["marker-levels"] ?? "").split(separator:",").enumerated().compactMap { index, value -> String? in
            guard let level = Int(value), (0...100).contains(level) else { return nil }
            let title = index < names.count && !names[index].isEmpty ? names[index] : "Supply \(index+1)"
            return "\(title) \(level)%"
        }.joined(separator:" · ")
    }
    var status:String {
        let reasons = options["printer-state-reasons"] ?? ""
        if ["offline","not-connected","printer-unreachable","connecting-to-device","shutdown"].contains(where:{ reasons.contains($0) }) { return "Offline" }
        if options["printer-is-accepting-jobs"] == "false" { return "Jobs paused" }
        if reasons.contains("media-jam") { return "Paper jam" }
        if reasons.contains("cover-open") { return "Cover open" }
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
// A conservative test: retain pages with text, annotations or even a small mark.
func looksBlank(_ page:PDFPage) -> Bool {
    guard page.annotations.isEmpty,
          (page.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
          let ref = page.pageRef,
          let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:512,
                              space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
          let buffer = ctx.data else { return false }
    let box = CGRect(x:0,y:0,width:512,height:512)
    ctx.setFillColor(gray:1,alpha:1)
    ctx.fill(box)
    ctx.concatenate(ref.getDrawingTransform(.cropBox,rect:box,rotate:0,preserveAspectRatio:true))
    ctx.drawPDFPage(ref)
    ctx.flush()
    return !UnsafeRawBufferPointer(start:buffer,count:512*512).contains { $0 < 253 }
}

struct PageEdits:Equatable {
    var order:[Int] = []
    var overrides:[Int:Bool] = [:]
    mutating func move(_ id:Int, to target:Int, count:Int) {
        if order.isEmpty { order = Array(0..<count) }
        guard let a = order.firstIndex(of:id), let b = order.firstIndex(of:target) else { return }
        order.remove(at:a)
        order.insert(id,at:b)
    }
}

struct Format: Equatable {
    var edits = PageEdits()
    var skipped = Set<Int>()
    var economy = false
    func unchanged(_ doc:PDFDocument) -> Bool {
        guard self == Format() else { return false }
        for i in 0..<doc.pageCount {
            guard !Task.isCancelled, let page = doc.page(at:i), page.rotation == 0,
                  page.bounds(for:.cropBox) == CGRect(x:0,y:0,width:612,height:792),
                  page.bounds(for:.mediaBox) == page.bounds(for:.cropBox) else { return false }
        }
        return true
    }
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
        if !edits.overrides.isEmpty || !edits.order.isEmpty || !skipped.isEmpty {
            let eligible = Set(ids).subtracting(skipped)
            let sequence = edits.order.isEmpty ? Array(0..<doc.pageCount) : edits.order
            ids = sequence.filter { edits.overrides[$0] ?? eligible.contains($0) }
        }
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
            if slot == perSheet-1 || index == ids.count-1 {
                if economy {
                    ctx.setFillColor(gray:1,alpha:0.22)
                    ctx.fill(rect)
                }
                ctx.endPDFPage()
            }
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
        let pill = NSView()
        var hide:DispatchWorkItem?
        @objc func scrolled(_ note:Notification) {
            guard let view, let doc = view.document, let page = view.currentPage else { return }
            let index = doc.index(for:page)
            guard index < doc.pageCount else { return }
            badge.stringValue = "  Page \(index+1) of \(doc.pageCount)  "
            pill.isHidden = false
            hide?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.pill.isHidden = true }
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
        let pill = c.pill
        pill.isHidden = true
        pill.translatesAutoresizingMaskIntoConstraints = false
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.alignment = .center
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
        pill.layer?.cornerRadius = 13
        badge.textColor = .white
        badge.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        view.addSubview(pill)
        pill.addSubview(badge)
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo:view.centerXAnchor),
            pill.topAnchor.constraint(equalTo:view.topAnchor,constant:18),
            pill.heightAnchor.constraint(equalToConstant:26),
            badge.centerYAnchor.constraint(equalTo:pill.centerYAnchor),
            badge.centerXAnchor.constraint(equalTo:pill.centerXAnchor),
            pill.widthAnchor.constraint(equalTo:badge.widthAnchor,constant:12)
        ])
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
    @State private var info = false
    @State var refreshing = false
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text("Destination").fontWeight(.medium)
                Spacer()
                if let p = devices.first(where:{$0.id == name}) {
                    Button { info.toggle() } label: {
                        Image(systemName:"info.circle").frame(width:24,height:24)
                    }.buttonStyle(.plain).help("Printer information").accessibilityLabel("Printer information")
                    .popover(isPresented:$info) {
                        VStack(alignment:.leading,spacing:12) {
                            Text(p.name).font(.headline)
                            if let model = p.options["printer-make-and-model"] { Text(model).foregroundStyle(.secondary) }
                            LabeledContent("Status",value:p.status.isEmpty ? "Unknown" : p.status)
                            if !p.connection.isEmpty { LabeledContent("Connection",value:p.connection) }
                            LabeledContent("Queue",value:p.id)
                            Divider()
                            Text("Ink and toner").fontWeight(.medium)
                            Text(p.supplies.isEmpty ? "Levels unavailable for this printer." : p.supplies)
                                .fixedSize(horizontal:false,vertical:true)
                        }.padding(18).frame(width:320)
                    }
                }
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
                        Button(action:reload) { Image(systemName:"arrow.clockwise").frame(width:24,height:24) }.buttonStyle(.plain).help("Refresh printers").accessibilityLabel("Refresh printers").disabled(refreshing)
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

        }.task {
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(nanoseconds:5_000_000_000)
            }
        }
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
struct PageTile:View {
    let doc:PDFDocument
    let index:Int
    let selected:Bool
    let blank:Bool
    let toggle:()->Void
    @State var image:NSImage?
    var body:some View {
        Button(action:toggle) {
            VStack(spacing:5) {
                ZStack(alignment:.topTrailing) {
                    Color.white
                    if let image { Image(nsImage:image).resizable().scaledToFit() }
                    Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(selected ? Color.white : Color.gray,Color.accentColor)
                        .background(Circle().fill(.white)).padding(3)
                }.frame(width:60,height:76)
                    .clipShape(RoundedRectangle(cornerRadius:5))
                    .overlay(RoundedRectangle(cornerRadius:5).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.4),lineWidth:1.5))
                    .opacity(selected ? 1 : 0.55)
                Text(blank ? "\(index+1) · Blank" : "\(index+1)").font(.caption.monospacedDigit())
            }.padding(3).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("Page \(index+1)")
            .accessibilityValue(selected ? "Included" : "Excluded")
            .help(selected ? "Click to exclude. Drag to reorder." : "Click to include. Drag to reorder.")
            .task(id:index) {
                await Task.yield()
                if !Task.isCancelled { image = doc.page(at:index)?.thumbnail(of:CGSize(width:120,height:152),for:.cropBox) }
            }
    }
}

func grayscalePDF(_ data:Data) throws -> Data {
    let failure = Failure("Couldn’t save this PDF in black and white.")
    let output = NSMutableData()
    guard let doc = PDFDocument(data:data),let sink = CGDataConsumer(data:output as CFMutableData),
          let pdf = CGContext(consumer:sink,mediaBox:nil,nil) else { throw failure }
    for index in 0..<doc.pageCount {
        try autoreleasepool {
            guard let page = doc.page(at:index)?.pageRef else { throw failure }
            var box = page.getBoxRect(.mediaBox)
            let bounds = NSData(bytes:&box,length:MemoryLayout<CGRect>.size)
            guard let bitmap = CGContext(data:nil,width:Int(box.width*3),height:Int(box.height*3),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else { throw failure }
            bitmap.scaleBy(x:3,y:3)
            bitmap.setFillColor(gray:1,alpha:1)
            bitmap.fill(box)
            bitmap.drawPDFPage(page)
            guard let image = bitmap.makeImage() else { throw failure }
            pdf.beginPDFPage([kCGPDFContextMediaBox as String:bounds] as CFDictionary)
            pdf.draw(image,in:box)
            pdf.endPDFPage()
        }
    }
    pdf.closePDF()
    return output as Data
}

struct ChoiceRow:View {
    let title:String
    let first:String
    let second:String
    @Binding var value:Bool
    var body:some View {
        HStack(spacing:8) {
            Text(title).frame(width:54,alignment:.leading)
            HStack(spacing:2) {
                segment(first,false)
                segment(second,true)
            }.padding(3).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
        }.accessibilityElement(children:.contain).accessibilityLabel(title)
    }
    func segment(_ label:String,_ flag:Bool) -> some View {
        Button { value = flag } label: {
            Text(label).font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.9)
                .frame(maxWidth:.infinity).frame(height:26)
                .background(value == flag ? Color(nsColor:.controlBackgroundColor) : Color.clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(value == flag ? .isSelected : [])
    }
}
struct Job: View {
    @State private var history:[PageEdits] = []
    @State private var editingPages = false
    @State private var scan = false
    @State private var scanning = false
    @State private var token = UUID().uuidString
    private func remember() {
        if history.count == 30 { history.removeFirst() }
        history.append(format.edits)
    }
    private var strip:some View {
        let included = Set(format.selection(source))
        let order = format.edits.order.isEmpty ? Array(0..<source.pageCount) : format.edits.order
        return VStack(spacing:6) {
            HStack {
                Text("Click to select · Drag to reorder").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Undo") {
                    if let last = history.popLast() { format.edits = last }
                }.disabled(history.isEmpty)
                Button("Reset") { remember(); format.edits = PageEdits() }
                    .disabled(format.edits == PageEdits())
            }.controlSize(.small)
            ScrollView(.horizontal) {
                LazyHStack(spacing:10) {
                    ForEach(order,id:\.self) { id in
                        PageTile(doc:source,index:id,selected:included.contains(id),blank:format.skipped.contains(id)) {
                            remember()
                            format.edits.overrides[id] = !included.contains(id)
                        }
                        .draggable(token + "/" + String(id))
                        .dropDestination(for:String.self) { values, _ in
                            guard let value = values.first, value.hasPrefix(token+"/"),
                                  let from = Int(value.dropFirst(token.count+1)), from != id,
                                  (0..<source.pageCount).contains(from) else { return false }
                            remember()
                            format.edits.move(from,to:id,count:source.pageCount)
                            return true
                        }
                    }
                }.padding(.horizontal,3)
            }.frame(height:116)
        }.padding(12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
    }
    private var canvas:some View {
        VStack(spacing:8) {
            HStack {
                Button { editingPages.toggle() } label: {
                    Label(editingPages ? "Done" : "Edit pages",systemImage:"rectangle.stack")
                }.disabled(scanning)
                Spacer()
                if scanning { ProgressView().controlSize(.small) }
                else if scan { Text("\(format.skipped.count) blank").font(.caption).foregroundStyle(.secondary) }
                Toggle("Skip blank pages",isOn:$scan).toggleStyle(.switch).controlSize(.small)
            }
            Group {
                if rendered != layout {
                    ProgressView("Preparing preview…")
                } else if let result {
                    Preview(doc:result).saturation(format.mono ? 0 : 1)
                } else {
                    Text(format.selection(source).isEmpty ? "No pages selected. Change Pages or use Edit pages." : "Couldn’t prepare this PDF.")
                        .foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            if editingPages { strip.disabled(scanning) }
        }.disabled(busy)
        .task(id:scan) {
            format.skipped = []
            scanning = scan
            guard scan else { return }
            let input = bytes
            let work = Task.detached(priority:.utility) { () -> Set<Int> in
                var blank = Set<Int>()
                guard let document = PDFDocument(data:input) else { return blank }
                for i in 0..<document.pageCount {
                    if Task.isCancelled { break }
                    autoreleasepool {
                        if let page = document.page(at:i), looksBlank(page) { blank.insert(i) }
                    }
                }
                return blank
            }
            let found = await withTaskCancellationHandler(operation:{ await work.value },onCancel:{ work.cancel() })
            guard !Task.isCancelled else { return }
            format.skipped = found
            scanning = false
            if !found.isEmpty { editingPages = true }
        }
    }
    private func copyButton(_ symbol:String,_ change:Int) -> some View {
        Button { quantity = String(min(99,max(1,copies+change))) } label: {
            Image(systemName:symbol).font(.system(size:12,weight:.semibold))
                .frame(width:28,height:28).background(.quaternary,in:Circle()).contentShape(Circle())
        }.buttonStyle(.plain)
            .disabled(change < 0 ? copies <= 1 : copies >= 99)
            .accessibilityLabel(change < 0 ? "Fewer copies" : "More copies")
    }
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
            canvas
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    Text("Print").font(.title2.weight(.semibold))
                    Spacer()
                    Button { app.settings() } label: { Image(systemName:"gearshape").frame(width:26,height:26) }
                        .buttonStyle(.plain).help("Settings (⌘,)").accessibilityLabel("Settings")
                        .keyboardShortcut(",",modifiers:.command)
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        Destination(name:$name,readiness:{ ready = $0 })
                        Picker("Pages",selection:$format.parity) {
                            Text("All (\(source.pageCount))").tag(0)
                            Text("Odd pages").tag(1)
                            Text("Even pages").tag(2)
                            Text("Custom").tag(3)
                        }
                        .onChange(of:format.parity) { _,_ in
                            format.edits.overrides.removeAll()
                            history.removeAll()
                        }
                        if format.parity == 3 {
                            TextField("1–3, 5",text:$format.range).accessibilityLabel("Page range")
                        }
                        HStack {
                            Text("Copies")
                            Spacer()
                            copyButton("minus",-1)
                            TextField("1",text:$quantity).textFieldStyle(.plain).monospacedDigit().frame(width:48,height:28).background(.quaternary,in:RoundedRectangle(cornerRadius:8)).multilineTextAlignment(.center).accessibilityLabel("Copies")
                            copyButton("plus",1)
                        }
                        if copies == 0 { Text("Enter 1 to 99 copies.").foregroundStyle(.red) }
                        Divider()
                        ChoiceRow(title:"Layout",first:"Portrait",second:"Landscape",value:$format.landscape)
                        ChoiceRow(title:"Color",first:"Black & white",second:"Color",value:Binding(get:{ !format.mono },set:{ format.mono = !$0 }))
                        ChoiceRow(title:"Sides",first:"One-sided",second:"Two-sided",value:$twoSided)
                        Toggle("Save ink",isOn:$format.economy).toggleStyle(.switch).controlSize(.small)
                            .help("Lighten text and images.")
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
                    Button(action:exportPDF) { Image(systemName:"square.and.arrow.up").frame(width:24,height:28) }
                        .buttonStyle(.plain).help("Save PDF (⌘S)").accessibilityLabel("Save PDF")
                        .keyboardShortcut("s",modifiers:.command)
                        .disabled(scanning || rendered != layout || output == nil)
                    Button("Cancel",action:close).keyboardShortcut(.cancelAction)
                    Button(busy ? "Sending…" : "Print",action:submit)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(scanning || !ready || copies == 0 || rendered != layout || result == nil)
                }.controlSize(.large)
            }.padding(22).frame(width:368).glassPanel().disabled(busy)
        }.padding(16).background(.thinMaterial)
         .task(id:layout) {
            let plan = layout
            let input = bytes
            if source.pageCount <= 4 && plan.unchanged(source) {
                output = bytes
                result = source
                rendered = plan
                return
            }
            if rendered != nil { try? await Task.sleep(nanoseconds:80_000_000) }
            guard !Task.isCancelled else { return }
            let task = Task.detached(priority:.userInitiated) { () -> Data? in
                guard let doc = PDFDocument(data:input) else { return nil }
                if plan.unchanged(doc) { return input }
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
    func exportPDF() {
        guard let data = output, rendered == layout, !scanning else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "SimplePrint.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let gray = format.mono
        busy = true
        error = ""
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let pdf = gray ? try grayscalePDF(data) : data
                try pdf.write(to:url,options:.atomic)
            } catch {
                DispatchQueue.main.async { self.error = error.localizedDescription }
            }
            DispatchQueue.main.async { busy = false }
        }
    }
    func submit() {
        guard !scanning, ready, copies > 0, rendered == layout, let data = output, !name.isEmpty, name.lowercased() != "simpleprint" else { return }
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

func administer(_ args:[String]) throws {
            let command = (["/usr/sbin/lpadmin"]+args).map { "'" + $0.replacingOccurrences(of:"'",with:"'\\''") + "'" }.joined(separator:" ")
            let script = "on run argv\n do shell script (item 1 of argv) with administrator privileges\nend run"
            try run("/usr/bin/osascript",["-e",script,command])
}
func definition() -> Data? {
    guard let url = Bundle.main.url(forResource:"SimplePrint",withExtension:"ppd") else { return nil }
    return try? Data(contentsOf:url)
}
func needsUpdate() -> Bool {
    guard let data = definition() else { return false }
    return UserDefaults.standard.data(forKey:"installedDefinition") != data
}
func updateQueue(allowPrompt:Bool) throws {
    guard needsUpdate(), installed(), let path = Bundle.main.path(forResource:"SimplePrint",ofType:"ppd") else { return }
    let args = ["-p","SimplePrint","-P",path]
    do { try run("/usr/sbin/lpadmin",args) }
    catch {
        guard allowPrompt, installed() else { throw error }
        try administer(args)
    }
    if installed() { UserDefaults.standard.set(definition(),forKey:"installedDefinition") }
}
struct SettingsPane:View {
    @State var pending = needsUpdate()

    @AppStorage("printer") var name = ""
    @State var active = installed()
    @State var login = SMAppService.mainApp.status == .enabled
    @State var note = ""
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            Label("SimplePrint",systemImage:"printer.fill").font(.title.weight(.semibold))
            Text(active ? "Choose SimplePrint in the print dialog and set copies to one." : "Add SimplePrint to your Mac’s printer list. You may need an administrator password.")
                .fixedSize(horizontal:false,vertical:true)
            if active && pending {
                Button("Update printer definition") {
                    do { try updateQueue(allowPrompt:true); pending = needsUpdate(); note = "" }
                    catch { note = error.localizedDescription }
                }
            }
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
        }.padding(26).frame(width:480).fixedSize(horizontal:false,vertical:true).background(.regularMaterial)
    }
    func configure() {
        do {
            guard let path = Bundle.main.path(forResource:"SimplePrint",ofType:"ppd") else { throw Failure("Missing printer definition.") }
            if !active, (try? run("/usr/bin/lpstat",["-v","SimplePrint"])) != nil {
                throw Failure("Another printer already uses this name.")
            }
            guard active == installed() else { active = installed(); return }
            let args = active ? ["-x","SimplePrint"] : ["-p","SimplePrint","-E","-D","SimplePrint","-v",uri,"-P",path,"-o","printer-is-shared=false"]
            try administer(args)
            UserDefaults.standard.set(active ? nil : definition(),forKey:"installedDefinition")
            active = installed()
            pending = needsUpdate()
            note = ""
        } catch { note = error.localizedDescription }
    }
}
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
    var listener:NWListener?
    var windows = [NSWindow]()
    var prefs:NSWindow?
    var standby:NSWindow?
    var resizeObserver:NSObjectProtocol?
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
            standby = prepareJob()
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
        if let observer = resizeObserver { NotificationCenter.default.removeObserver(observer) }
        w.contentView?.postsFrameChangedNotifications = true
        resizeObserver = NotificationCenter.default.addObserver(forName:NSView.frameDidChangeNotification,object:w.contentView,queue:.main) { [weak w] _ in
            guard let w, let view = w.contentView, abs(view.fittingSize.height-view.frame.height)>1 else { return }
            w.setContentSize(view.fittingSize)
        }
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
    var plan = Format()
    plan.edits.move(1,to:0,count:2)
    precondition(plan.selection(doc) == [1,0])
    plan.skipped = [1]
    precondition(plan.selection(doc) == [0])
    plan.edits.overrides[1] = true
    plan.edits.overrides[0] = false
    precondition(plan.selection(doc) == [1])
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
    precondition(looksBlank(testDoc.page(at:0)!))
    precondition(!looksBlank(testDoc.page(at:1)!))
    precondition(Format().unchanged(testDoc) && !plan.unchanged(testDoc))
    let light = PDFDocument(data:plan.render(testDoc)!)!
    precondition(light.pageCount == 1 && !looksBlank(light.page(at:0)!))
    precondition(Printer(id:"ink",options:["marker-names":"Black","marker-levels":"42"],standard:false).supplies == "Black 42%")
    let gray = try! grayscalePDF(sample as Data)
    let exported = PDFDocument(data:gray)!
    precondition(exported.pageCount == 2 && !looksBlank(exported.page(at:1)!))
    precondition(definition() != nil)
    exit(0)
}
let app = App()
let application = NSApplication.shared
application.delegate = app
application.run()
