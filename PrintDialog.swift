import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Network
import ServiceManagement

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
            badge.stringValue = "Page \(index+1) of \(doc.pageCount)"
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
            pill.heightAnchor.constraint(equalToConstant:28),
            badge.centerYAnchor.constraint(equalTo:pill.centerYAnchor),
            badge.centerXAnchor.constraint(equalTo:pill.centerXAnchor),
            pill.widthAnchor.constraint(equalTo:badge.widthAnchor,constant:24)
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
            let index = view.currentPage.flatMap { view.document?.index(for:$0) } ?? 0
            view.document = doc
            view.autoScales = true
            if index > 0, doc.pageCount > 0, let page = doc.page(at:min(index,doc.pageCount-1)) { view.go(to:page) }
        }
    }
}
struct RouteSwitch:View {
    let devices:[Printer]
    let printer:Printer
    let selected:String
    let choose:(Printer)->Void
    var body:some View {
        HStack(spacing:2) {
            ForEach(["USB","Network"],id:\.self) { kind in
                let option = printer.routes(devices).first { $0.connection == kind }
                let label = kind == "USB" ? "USB" : "Network"
                let ready = option?.available == true
                let active = option?.id == selected
                ZStack {
                    Button { if let option, ready { choose(option) } } label: {
                        Text(label).font(.callout).lineLimit(1).frame(width:76,height:24)
                            .background(active ? Color.accentColor : Color.clear,in:RoundedRectangle(cornerRadius:7))
                            .foregroundStyle(active ? Color.white : Color.primary)
                    }.buttonStyle(.plain).disabled(!ready).opacity(ready ? 1 : 0.5)
                    .accessibilityLabel(label).accessibilityValue(active ? "Selected" : ready ? "Available" : "Unavailable")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    if !ready { Color.clear.frame(width:76,height:24).contentShape(Rectangle()).help(option?.guidance ?? (kind == "USB" ? "Connect the USB cable to select" : "Connect the printer to your network to select")) }
                }.fixedSize()
            }
        }.padding(2).background(.quaternary,in:RoundedRectangle(cornerRadius:9)).fixedSize()
    }
}

struct PrinterChoices:View {
    let devices:[Printer]
    let selected:String
    let defaults:Bool
    let choose:(Printer)->Void
    private var rows:[Printer] {
        devices.filter { p in
            let group = p.routes(devices)
            return group.count == 1 || group[0].id == p.id
        }
    }
    var body:some View {
        ScrollView {
            VStack(spacing:3) {
                ForEach(rows) { p in
                    let group = p.routes(devices)
                    let current = group.first { $0.id == selected }
                    let live = p.availableRoute(devices,selected:selected)
                    let target = defaults ? (current ?? p.preferredRoute(devices)) : live
                    Button { choose(target) } label: {
                        HStack(spacing:8) {
                            PrinterHeading(p:defaults ? target : live,merged:group.count > 1 || p.rememberedPeer(devices) != nil)
                            if current != nil { Image(systemName:"checkmark").foregroundStyle(Color.accentColor) }
                        }.multilineTextAlignment(.leading).padding(.horizontal,10).frame(minHeight:56)
                            .background(current == nil ? Color.clear : Color.accentColor.opacity(0.11),in:RoundedRectangle(cornerRadius:10))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!defaults && !live.available)
                        .accessibilityAddTraits(current == nil ? [] : .isSelected)
                }
            }
        }.frame(height:min(300,CGFloat(rows.count)*60))
    }
}

struct Destination: View {
    @Binding var name:String
    let discovery:Task<[Printer],Never>
    let times:PreviewTimes
    var selection:(Printer?)->Void
    private func choose(_ p:Printer) {
        name = p.id
        selection(p)
        if p.routes(devices).count > 1, let key = p.routeKey(devices) { UserDefaults.standard.set(p.id,forKey:"route."+key) }
    }
    @State private var generation = UUID()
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
                            LabeledContent("Status",value:p.stateLabel)
                            if !p.connection.isEmpty { LabeledContent("Connection",value:p.connection) }
                            LabeledContent("Queue",value:p.id)
                            Divider()
                            SupplyView(p:p)
                        }.padding(18).frame(width:320)
                    }
                }
            }
            Button {
                showing = true
                reload()
            } label: {
                HStack {
                    let printer = devices.first { $0.id == name }
                    Group {
                    if let icon = printer?.icon {
                        Image(nsImage:icon).resizable().scaledToFit().frame(width:30,height:30)
                    } else { Image(systemName:"printer").frame(width:30) }
                    }.overlay(alignment:.bottomTrailing) {
                        if let printer { Circle().fill(printer.indicator).frame(width:10,height:10).overlay(Circle().stroke(Color(nsColor:.controlBackgroundColor),lineWidth:1.5)) }
                    }
                    VStack(alignment:.leading,spacing:2) {
                        Text(printer.map(title) ?? (name.isEmpty ? "Choose a printer" : loaded ? "Printer unavailable" : "Loading…"))
                            .fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                        .help(printer.map(title) ?? name)
                        if let p = printer {
                            let merged = p.routes(devices).count > 1 || p.rememberedPeer(devices) != nil
                            let detail = [merged ? "" : p.connection,p.stateLabel].filter { !$0.isEmpty }.joined(separator:" · ")
                            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(detail) }
                        }
                    }
                    Spacer()
                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                }.padding(9).background(.quaternary,in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                }.buttonStyle(.plain).popover(isPresented:$showing) {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text("Choose a printer").font(.headline)
                        Spacer()
                        Button(action:reload) { Image(systemName:"arrow.clockwise").frame(width:24,height:24) }.buttonStyle(.plain).help("Refresh printers").accessibilityLabel("Refresh printers").disabled(refreshing)
                    }
                    if devices.isEmpty { Text(refreshing ? "Looking for printers…" : "No printers found").foregroundStyle(.secondary) }
                    PrinterChoices(devices:devices,selected:name,defaults:false) { p in choose(p); showing = false }
                }.padding(18).frame(width:420).onExitCommand { showing = false }
            }
            if let p = devices.first(where:{$0.id == name}), p.routes(devices).count > 1 || p.rememberedPeer(devices) != nil {
                HStack {
                    Text("Connection")
                    Spacer()
                    RouteSwitch(devices:devices,printer:p,selected:name,choose:choose)
                }
            }
            if loaded && devices.isEmpty {
                Button("Add a printer in SimplePrint Settings…") { app.settings() }.buttonStyle(.link)
                } else if loaded && !name.isEmpty && devices.first(where:{$0.id == name})?.available != true {
                    if let peer = devices.first(where:{ $0.available && $0.rememberedPeer(devices) != nil && UserDefaults.standard.dictionary(forKey:$0.pairStorage)?["id"] as? String == name }) {
                        Button("Use "+peer.name+" via "+peer.route) { choose(peer) }.buttonStyle(.link)
                    } else if let current = devices.first(where:{$0.id == name}), current.availableRoute(devices,selected:name).available {
                        let other = current.availableRoute(devices,selected:name)
                        Button(current.route+" unavailable · Use "+other.route) { choose(other) }.buttonStyle(.link)
                    } else { Text(devices.first(where:{$0.id == name})?.guidance ?? "Choose another printer or save a PDF.") }
            }

        }.onDisappear { generation = UUID(); refreshing = false }.task {
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(nanoseconds:devices.first(where:{$0.id == name})?.offline == true ? 2_000_000_000 : 5_000_000_000)
            }
        }
    }
    func title(_ p:Printer) -> String {
        let routes = Set(p.routes(devices).map(\.id))
        let same = devices.filter { $0.name == p.name && ($0.id == p.id || !routes.contains($0.id)) }
        var label = p.name
        if same.count > 1 {
            let unique = !p.connection.isEmpty && same.filter{$0.connection == p.connection}.count == 1
            label += " — " + (unique ? p.connection : p.id)
        }
        return label
    }
    func reload() {
        guard !refreshing else { return }
        let request = UUID()
        generation = request
        refreshing = true
        let initialLoad = !loaded
        let pending = loaded ? Task.detached(priority:.utility) { livePrinters() } : discovery
        Task { @MainActor in
            let found = await pending.value
            guard request == generation else { return }
            if initialLoad { PreviewStats.shared.recordDiscovery(start:times.start,elapsed:times.elapsed()) }
            do {
                if !loaded, let initial = found.first(where:{$0.id == name}),
                   let key = initial.routeKey(found), UserDefaults.standard.string(forKey:"defaultRoute."+key) != nil {
                    name = initial.preferredRoute(found).id
                }
                if !loaded, !found.contains(where:{$0.id == name}), let peer = found.first(where:{
                    $0.rememberedPeer(found) != nil && UserDefaults.standard.dictionary(forKey:$0.pairStorage)?["id"] as? String == name
                }) { name = peer.id }
                selection(found.first { $0.id == name })
                devices = found
                loaded = true
                refreshing = false
            }
        }
    }
}

struct PageTile:View {
    let doc:PDFDocument
    let index:Int
    let selected:Bool
    let blank:Bool
    let angle:Int
    let toggle:()->Void
    @State var image:NSImage?
    var body:some View {
        Button(action:toggle) {
            VStack(spacing:5) {
                ZStack(alignment:.topTrailing) {
                    Color.white
                    if let image { Image(nsImage:image).resizable().scaledToFit().frame(width:angle % 180 == 0 ? 60 : 76,height:angle % 180 == 0 ? 76 : 60).rotationEffect(.degrees(Double(angle))).frame(width:60,height:76) }
                    Image(systemName:selected ? "checkmark.circle.fill" : "minus.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white,selected ? Color.accentColor : Color.gray)
                        .background(Circle().fill(.white)).padding(3)
                }.frame(width:60,height:76)
                    .clipShape(RoundedRectangle(cornerRadius:5))
                    .overlay(RoundedRectangle(cornerRadius:5).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.4),lineWidth:1.5))
                    .opacity(selected ? 1 : 0.55)
                Text(blank ? "\(index+1) · Blank" : selected ? "\(index+1)" : "\(index+1) · Skip").font(.caption.monospacedDigit())
            }.padding(3).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("Page \(index+1)")
            .accessibilityValue((blank ? "Blank, " : "") + (selected ? "Included" : "Excluded"))
            .help(selected ? "Click to exclude. Drag to reorder." : "Click to include. Drag to reorder.")
            .task(id:index) {
                await Task.yield()
                if !Task.isCancelled { image = doc.page(at:index)?.thumbnail(of:CGSize(width:120,height:152),for:.cropBox) }
            }
    }
}

struct ChoiceRow:View {
    let title:String
    let first:String
    let second:String
    @Binding var value:Bool
    var body:some View {
        HStack(spacing:8) {
            Text(title).frame(width:54,alignment:.leading)
            Picker(title,selection:$value) {
                Text(first).tag(false)
                Text(second).tag(true)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.regular)
                .frame(maxWidth:.infinity,minHeight:28)
            }.accessibilityElement(children:.contain)
    }
}
struct MarginEditor:View {
    @Binding var margins:SheetInsets
    @State private var open = false
    var body:some View {
        DisclosureGroup(isExpanded:$open) {
            VStack(spacing:10) {
                HStack {
                    ForEach([0.0,0.25,0.5,1.0],id:\.self) { amount in
                        Button(amount == 0 ? "None" : amount.formatted()+"″") {
                            margins = SheetInsets(top:amount,bottom:amount,left:amount,right:amount)
                        }
                    }
                }.controlSize(.small)
                edge("Top",$margins.top)
                edge("Bottom",$margins.bottom)
                edge("Left",$margins.left)
                edge("Right",$margins.right)
            }.padding(.top,8)
        } label: {
            HStack {
                Text("Sheet margins")
                Spacer()
                Text(margins == SheetInsets() ? "None" : "Custom").foregroundStyle(.secondary)
            }
        }
    }
    func edge(_ title:String,_ value:Binding<Double>) -> some View {
        HStack {
            Text(title).frame(width:50,alignment:.leading)
            Slider(value:value,in:0...2,step:0.05).accessibilityLabel(title+" margin in inches")
            Text(String(format:"%.2f″",value.wrappedValue)).monospacedDigit().frame(width:48)
        }
    }
}

enum CopyCount {
    static func parse(_ input:String) -> Int {
        let text = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let n = Int(text), (1...99).contains(n) else { return 0 }
        return n
    }
    static func step(_ input:String, by delta:Int) -> Int {
        let value = Int(input.trimmingCharacters(in:.whitespacesAndNewlines)) ?? 0
        if value > 99 { return 99 }
        if value < 1 { return 1 }
        return min(99,max(1,value+delta))
    }
}

func quickPrintPDF(_ input:Data, format:Format) throws -> Data {
    var risk = false
    guard let pdf = PDFDocument(data:input), let data = format.render(pdf,clipped:{ _ in risk = true }) else {
        throw Failure("Couldn’t prepare the preset.")
    }
    guard !risk else { throw Failure("Quick Print stopped because content may be clipped. Select the preset to review it.") }
    return data
}

struct Job: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cropped:[Int] = []
    private func turn(_ id:Int,by angle:Int) {
        remember()
        format.edits.rotate(id,by:angle)
    }
    @State private var history = EditHistory<PageEdits>()
    @State private var dropping:Int?
    #if STUDIO_SHOTS
    @State private var editingPages = CommandLine.arguments.contains("--edit")
    #else
    @State private var editingPages = false
    #endif
    @State private var scan = false
    @State private var scanning = false
    @State private var token = UUID().uuidString
    private func remember() {
        history.record(format.edits)
    }
    private var strip:some View {
        let included = Set(format.selection(source))
        let order = format.edits.order.isEmpty ? Array(0..<source.pageCount) : format.edits.order
        return VStack(spacing:6) {
            HStack {
                Text("Click to skip · Drag to reorder").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    if let previous = history.undo(format.edits) { format.edits = previous }
                } label: { Image(systemName:"arrow.uturn.backward").frame(width:24,height:24) }
                .disabled(!history.canUndo).help("Undo page edit").accessibilityLabel("Undo page edit")
                Button {
                    if let next = history.redo(format.edits) { format.edits = next }
                } label: { Image(systemName:"arrow.uturn.forward").frame(width:24,height:24) }
                .disabled(!history.canRedo).help("Redo page edit").accessibilityLabel("Redo page edit")
                Button("Reset") { remember(); format.edits = PageEdits() }
                    .disabled(format.edits == PageEdits())
            }.controlSize(.small)
            ScrollView(.horizontal) {
                LazyHStack(spacing:10) {
                    ForEach(order,id:\.self) { id in
                        VStack(spacing:3) {
                            PageTile(doc:source,index:id,selected:included.contains(id),blank:format.skipped.contains(id),angle:format.edits.turns[id] ?? 0) {
                            remember()
                            if format.edits.overrides.removeValue(forKey:id) == nil {
                                format.edits.overrides[id] = !included.contains(id)
                            }
                        }
                            HStack(spacing:10) {
                                Button { turn(id,by:-90) } label: { Image(systemName:"rotate.left").frame(width:24,height:24) }.help("Rotate page \(id+1) left")
                                Button { turn(id,by:90) } label: { Image(systemName:"rotate.right").frame(width:24,height:24) }.help("Rotate page \(id+1) right")
                            }.buttonStyle(.borderless)
                        }
                        .overlay { if dropping == id { RoundedRectangle(cornerRadius:9).stroke(Color.accentColor,lineWidth:2).allowsHitTesting(false) } }
                        .draggable(token + "/" + String(id))
                        .dropDestination(for:String.self) { values, _ in
                            guard let value = values.first, value.hasPrefix(token+"/"),
                                  let from = Int(value.dropFirst(token.count+1)), from != id,
                                  (0..<source.pageCount).contains(from) else { return false }
                            remember()
                            withAnimation(reduceMotion ? nil : .easeInOut(duration:0.16)) { format.edits.move(from,to:id,count:source.pageCount) }
                            return true
                        } isTargeted: { over in
                            if over { dropping = id } else if dropping == id { dropping = nil }
                        }
                    }
                }.padding(.horizontal,3)
            }.frame(height:144)
        }.padding(12).glassPanel(18)
    }
    private var canvas:some View {
        VStack(spacing:8) {
            HStack {
                Button { editingPages.toggle() } label: {
                    Label(editingPages ? "Done" : "Edit pages",systemImage:"rectangle.stack")
                }.disabled(scanning).buttonStyle(.borderless)
                Spacer()
                if scanning { ProgressView().controlSize(.small) }
                else if scan && !format.skipped.isEmpty { Text("\(format.skipped.count) blank").font(.caption).foregroundStyle(.secondary) }
                Toggle("Skip blank pages",isOn:$scan).toggleStyle(.switch).controlSize(.small)
            }.padding(.horizontal,14).padding(.vertical,9).glassPanel(18)
            Group {
                if let result {
                    Preview(doc:result)
                        .onAppear {
                            var sample = times
                            sample.preview = sample.elapsed()
                            PreviewStats.shared.record(sample)
                        }
                        .saturation(format.mono || monoOnly ? 0 : 1)
                        .opacity(rendered == layout ? 1 : 0.55)
                        .overlay { if rendered != layout { ProgressView().controlSize(.small) } }
                } else if rendered != layout {
                    ProgressView("Preparing preview…")
                } else if format.selection(source).isEmpty {
                    VStack(spacing:10) {
                        Image(systemName:"doc.on.doc").font(.title).foregroundStyle(.secondary)
                        Text("No pages selected").font(.headline)
                        Text("Check your page range or include all pages again.").foregroundStyle(.secondary)
                        Button("Include all pages") {
                            scan = false
                            format.skipped = []
                            format.parity = 0
                            format.custom = false
                            format.range = ""
                            format.edits.overrides.removeAll()
                            history = EditHistory<PageEdits>()
                        }.disabled(scanning).help("Keep page order and rotation, including blank pages.")
                    }.multilineTextAlignment(.center).padding()
                } else {
                    Text(PaperStock.find(format.paper)?.fits(format.margins,landscape:format.landscape) != true ? "Reduce the margins or choose larger paper in Advanced." : "Couldn’t prepare this PDF.")
                        .foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            if !cropped.isEmpty && rendered == layout {
                HStack {
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Content may be clipped on " + (cropped.count == 1 ? "page " : "pages ") + cropped.prefix(4).map(String.init).joined(separator:", ") + (cropped.count > 4 ? "…" : ""))
                        .font(.callout)
                    Spacer()
                    Button("Fit") { scaleDraft = nil; format.scale = 100 }
                }.padding(10).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
            }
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
        Button { quantity = String(CopyCount.step(quantity,by:change)) } label: {
            Image(systemName:symbol).font(.system(size:12,weight:.semibold))
                .frame(width:32,height:28).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(change < 0 ? copies == 1 : copies >= 99)
            .accessibilityLabel(change < 0 ? "Fewer copies" : "More copies")
    }
    @ObservedObject private var library = StyleLibrary.shared
    @State private var activeID:UUID?
    private var activePreset:SavedStyle? {
        if let id = activeID, let entry = library.data.entries.first(where:{$0.id == id}) { return entry }
        return nil
    }
    @State private var saving = false
    @State private var draft = ""
    @State private var warning = ""
    private var style:PrintStyle { PrintStyle(format,duplex:twoSided,edge:flip,quality:quality) }
    private func apply(_ preset:PrintStyle) {
        guard preset.valid else { return }
        activeID = library.data.entries.first(where:{$0.style == preset})?.id
        scaleDraft = nil
        format = preset.applying(to:format)
        twoSided = preset.duplex
        flip = FlipEdge(rawValue:preset.edge) ?? .automatic
        quality = preset.quality
        selections = [:]
        error = ""
    }
    private var presetMenu:some View {
        Menu {
            ForEach(library.data.entries) { item in
                Button { apply(item.style); activeID = item.id } label: {
                    if item.id == activePreset?.id && item.style == style { Label(item.name,systemImage:"checkmark") }
                    else { Text(item.name) }
                }
            }
            if !library.data.entries.isEmpty {
                Divider()
                Menu("Quick Print") {
                    ForEach(library.data.entries) { item in
                        Button("Print with "+item.name) { submit(quick:item.style) }
                            .disabled(exportOnly(item.style.paper))
                    }
                }.disabled(!ready || scanning || copies == 0 || result == nil || invalidScale || rendered != layout)
            }
            Divider()
            if let item = activePreset, item.style != style {
                Button("Update “"+item.name+"”…") { draft = item.name; warning = ""; saving = true }
            }
            Button("Save New Preset…") { draft = ""; warning = ""; saving = true }
            Button("Use General Defaults") { apply(PrintStyle(.preferred(),duplex:UserDefaults.standard.bool(forKey:"duplex"))); activeID = nil }
        } label: {
            Text(activePreset.map { $0.name + ($0.style == style ? "" : " •") } ?? "Presets").lineLimit(1).truncationMode(.middle)
        }.frame(maxWidth:185).help(activePreset.map { $0.name + ($0.style == style ? "" : " · Modified") } ?? "Presets")
        .popover(isPresented:$saving) {
            VStack(alignment:.leading,spacing:12) {
                let update:UUID? = activePreset.flatMap { $0.name == draft && $0.style != style ? $0.id : nil }
                Text(update == nil ? "Save preset" : "Update preset").font(.headline)
                TextField("Preset name",text:$draft)
                Text(style.summary).font(.callout).foregroundStyle(.secondary)
                Text(update == nil ? "Excludes copies, page edits and printer-specific options." : "Updates this preset for every printer that uses it.").font(.caption)
                if !warning.isEmpty { Text(warning).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Cancel") { saving = false }.keyboardShortcut(.cancelAction)
                    Button(update == nil ? "Save" : "Update") {
                        do {
                            if let id = update, let index = library.data.entries.firstIndex(where:{$0.id == id}), style.valid {
                                library.data.entries[index].style = style
                                activeID = id
                            } else {
                                try library.data.insert(draft,style)
                                activeID = library.data.entries.last?.id
                            }
                            saving = false
                        }
                        catch { warning = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(18).frame(width:300).onExitCommand { saving = false }
        }
    }
    let source:PDFDocument
    let bytes:Data
    let discovery:Task<[Printer],Never>
    let times:PreviewTimes
    let close:()->Void
    @State private var drafts:[String:(PrintStyle,[String:String],UUID?)] = [:]
    @State private var exporting = false
    @State var name = UserDefaults.standard.string(forKey:"printer") ?? ""
    @State var format = Format.preferred()
    @State var quantity = "1"
    var copies:Int { CopyCount.parse(quantity) }
    @State private var selected:Printer?
    private var printHelp:String {
        if !ready { return selected?.guidance ?? (name.isEmpty ? "Choose a printer" : "Printer unavailable") }
        if copies == 0 { return "Enter 1 to 99 copies" }
        if invalidScale { return "Enter a scale from 10% to 200%" }
        if pdfOnly { return "Choose a supported paper size" }
        if scanning { return "Checking for blank pages" }
        if rendered != layout { return "Preparing preview" }
        return result == nil ? "Check pages and margins" : "Print"
    }
    private var ready:Bool { selected?.id == name && selected?.available == true }
    private var monoOnly:Bool { selected?.monoOnly == true }
    private var simplexOnly:Bool { selected?.simplexOnly == true }
    @State var rendered:Format?
    @State var output:Data?
    var layout:Format { var value = format; value.mono = false; return value }
    @State var twoSided = UserDefaults.standard.bool(forKey:"duplex")
    @State var flip = FlipEdge.automatic
    @State var selections:[String:String] = [:]
    @State var quality = 0
    @State var collate = true
    var duplex:String { flip.sides(twoSided:twoSided,landscape:format.landscape) }
    @State private var reportedSizes = [String:Set<String>]()
    private var pdfOnly:Bool { exportOnly(format.paper) }
    private func exportOnly(_ paper:String) -> Bool {
        guard let sizes = reportedSizes[name], !sizes.isEmpty else { return false }
        return !sizes.contains(paper.hasPrefix("Custom.") ? "Custom" : paper)
    }
    @State var expanded = false
    @State var result:PDFDocument?
    @State var error = ""
    @State var busy = false
    var body:some View {
        HStack(spacing:16) {
            canvas
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text("Print").font(.title2.weight(.semibold))
                    Spacer()
                    presetMenu
                    Button { app.settings() } label: { Image(systemName:"gearshape").frame(width:26,height:26) }
                        .buttonStyle(.plain).help("Settings (⌘,)").accessibilityLabel("Settings")
                        .keyboardShortcut(",",modifiers:.command)
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        Destination(name:$name,discovery:discovery,times:times,selection:{ selected = $0 })
                        pagePicker
                        HStack {
                            Text("Copies")
                            Spacer()
                            HStack(spacing:0) {
                                copyButton("minus",-1)
                                TextField("1",text:$quantity).textFieldStyle(.plain).monospacedDigit()
                                    .frame(width:44,height:28).multilineTextAlignment(.center).accessibilityLabel("Copies")
                                copyButton("plus",1)
                            }.background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                        }
                        if copies == 0 { Text("Enter 1 to 99 copies.").foregroundStyle(.red) }
                        Divider()
                        ChoiceRow(title:"Layout",first:"Portrait",second:"Landscape",value:$format.landscape)
                        if !monoOnly { ChoiceRow(title:"Color",first:"Black & white",second:"Color",value:Binding(get:{ !format.mono },set:{ format.mono = !$0 })) }
                        if !simplexOnly { ChoiceRow(title:"Sides",first:"One-sided",second:"Two-sided",value:$twoSided) }
                        Divider()
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration:0.16)) { expanded.toggle() }
                        } label: {
                            HStack {
                                Text("Advanced").fontWeight(.medium)
                                if format.economy {
                                    Image(systemName:"drop").help("Save ink is on").accessibilityLabel("Save ink on")
                                }
                                Spacer()
                                Text((PaperStock.find(format.paper)?.title ?? format.paper) + " · " + String(Int(format.scale)) + "%")
                                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(expanded ? 90 : 0))
                            }.frame(maxWidth:.infinity,minHeight:36)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                        if expanded { advanced }

                    }.padding(4)
                }
                Divider()
                if busy {
                    HStack { ProgressView().controlSize(.small); Text(exporting ? "Saving PDF…" : "Sending to "+(selected?.name ?? "printer")+"…").lineLimit(2) }.font(.callout)
                } else if invalidScale { Text("Enter 10–200% in Advanced or choose Fit.").font(.callout).foregroundStyle(.red) }
                else if pdfOnly && error.isEmpty {
                    Text("This size is available for PDF export. Choose a listed size in Advanced to print.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                } else if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
                HStack {
                    let count = format.selection(source).count
                    let total = count * copies
                    let sheets = format.sheets(count,copies:copies,duplex:twoSided && !simplexOnly)
                    VStack(alignment:.leading,spacing:2) {
                        if copies == 0 { Text("Check copies").font(.callout) }
                        else if count == 0 { Text("No pages").font(.callout) }
                        else {
                        Text("\(sheets) \(sheets == 1 ? "sheet" : "sheets")")
                        Text("\(total) \(total == 1 ? "page" : "pages")").font(.caption).foregroundStyle(.secondary)
                        }
                    }.monospacedDigit().fixedSize()
                        .help("Physical sheets for all copies, including layout and two-sided printing.")
                    Spacer()
                    Button(action:exportPDF) { Image(systemName:"square.and.arrow.up").frame(width:24,height:28) }
                        .buttonStyle(.plain).help("Save PDF (⌘S)").accessibilityLabel("Save PDF")
                        .keyboardShortcut("s",modifiers:.command)
                        .disabled(scanning || invalidScale || rendered != layout || output == nil)
                    Button("Cancel",action:close).keyboardShortcut(.cancelAction)
                    Button(busy ? (exporting ? "Saving…" : "Sending…") : "Print",action:{ submit() })
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(scanning || !ready || pdfOnly || copies == 0 || invalidScale || rendered != layout || result == nil)
                        .overlay { if printHelp != "Print" { Color.clear.contentShape(Rectangle()).help(printHelp) } }
                        .help(printHelp).accessibilityHint(printHelp)
                }.controlSize(.regular)
                }.padding(18).frame(width:364).glassPanel().disabled(busy)
                }.padding(14).background(Color(nsColor:.windowBackgroundColor))
         .onChange(of:name,initial:true) { old,queue in
             if old != queue && !old.isEmpty { drafts[old] = (style,selections,activeID) }
             activeID = nil
             if let draft = drafts[queue] {
                 apply(draft.0)
                 selections = draft.1
                 activeID = draft.2
             } else {
                 let defaults = UserDefaults.standard
                 let paired = defaults.dictionary(forKey:"mergedRoute."+old)?["id"] as? String
                 if !old.isEmpty && paired == queue {
                     // Keep the document layout. Driver keys may differ between queues.
                     selections = [:]
                     error = ""
                 } else if let preset = library.data.preferred(queue,remember:defaults.bool(forKey:"remember")) {
                     apply(preset)
                 } else if !old.isEmpty {
                     apply(PrintStyle(.preferred(),duplex:defaults.bool(forKey:"duplex")))
                 }
             }
         }
        .onChange(of:format.paper) { _,_ in error = "" }
        .task(id:layout) {
            let plan = layout
            let input = bytes
            if source.pageCount <= 4 && plan.unchanged(source) {
                cropped = []
                output = bytes
                result = source
                rendered = plan
                return
            }
            if rendered != nil { try? await Task.sleep(nanoseconds:80_000_000) }
            guard !Task.isCancelled else { return }
            let task = Task.detached(priority:.userInitiated) { () -> (Data?,[Int],Bool) in
                guard let doc = PDFDocument(data:input) else { return (nil,[],false) }
                if plan.unchanged(doc) { return (input,[],true) }
                var pages = [Int]()
                let pdf = plan.render(doc) { pages.append($0) }
                return (pdf,pages,false)
            }
            let (data,marks,reuse) = await withTaskCancellationHandler(operation:{ await task.value }, onCancel:{ task.cancel() })
            guard !Task.isCancelled else { return }
            cropped = marks
            output = data
            result = reuse ? source : data.flatMap { PDFDocument(data:$0) }
            rendered = plan
        }
    }
    // Keep the original filter intact so Undo also restores Odd/Even and blank-page exceptions.
    private var pagePicker:some View {
        let manual = !format.edits.overrides.isEmpty
        let ids = manual ? format.selection(source) : []
        let mode = manual ? (ids.count == source.pageCount ? 0 : 3) : format.parity
        let range = manual ? pageRanges(ids) : format.range
        return VStack(alignment:.leading,spacing:6) {
            Picker("Pages",selection:Binding(get:{ mode },set:{ value in
                if value == 3 { format.range = range }
                format.custom = false
                format.parity = value
                format.edits.overrides.removeAll()
                history = EditHistory<PageEdits>()
            })) {
                Text("All (\(source.pageCount))").tag(0)
                Text("Odd pages").tag(1)
                Text("Even pages").tag(2).disabled(source.pageCount < 2)
                Text("Custom").tag(3)
            }
            if mode == 3 {
                TextField("1-3, 5",text:Binding(get:{ range },set:{ value in
                    format.parity = 3
                    format.range = value
                    format.edits.overrides.removeAll()
                    history = EditHistory<PageEdits>()
                })).accessibilityLabel("Page range")
                if !range.isEmpty && pages(range,source.pageCount).isEmpty {
                    Text("Use page numbers from 1 to \(source.pageCount), in ascending ranges.").font(.caption).foregroundStyle(.red)
                }
            }
        }
    }
    @State private var scaleDraft:String?
    private var invalidScale:Bool { scaleDraft.map { scalePercent($0) == nil } ?? false }
    private var advanced:some View {
        VStack(alignment:.leading,spacing:12) {
            if twoSided && !simplexOnly {
            Picker("Flip on",selection:$flip) {
                Text(format.landscape ? "Auto (short edge)" : "Auto (long edge)").tag(FlipEdge.automatic)
                Text("Long edge").tag(FlipEdge.long)
                Text("Short edge").tag(FlipEdge.short)
            }
            }
            if name.isEmpty {
                PaperPicker(paper:$format.paper,landscape:format.landscape)
            } else {
                DeviceControls(queue:name,paper:$format.paper,landscape:format.landscape,selections:$selections,quality:$quality) { queue,sizes in
                    reportedSizes[queue] = sizes
                }.id(name)
            }
            Toggle("Save ink",isOn:$format.economy).toggleStyle(.switch).controlSize(.small)
                .help("Lighten text and images for this job.")
            MarginEditor(margins:$format.margins)
            Picker("Pages per sheet",selection:$format.perSheet) {
                ForEach([1,2,4,6,9,16],id:\.self) { n in Text("\(n)").tag(n) }
            }
            HStack {
                Text("Scale")
                Slider(value:Binding(get:{ format.scale },set:{ scaleDraft = nil; format.scale = $0 }),in:10...200,step:1).accessibilityLabel("Scale")
                TextField("100%",text:Binding(get:{ scaleDraft ?? "\(Int(format.scale))%" },set:{ text in
                    scaleDraft = text
                    if let value = scalePercent(text) { format.scale = value }
                })).frame(width:56).monospacedDigit().multilineTextAlignment(.trailing)
                    .accessibilityLabel("Scale percentage").onSubmit { if !invalidScale { scaleDraft = nil } }
                Button("Fit") { scaleDraft = nil; format.scale = 100 }
            }

            .onChange(of:quality) { _,value in
                if value != 0 {
                    selections = selections.filter { !["Resolution","Driver quality"].contains(DeviceOption.labels[$0.key.lowercased()] ?? "") }
                }
            }
            Toggle("Reverse page order",isOn:$format.reverse)
            if copies > 1 { Toggle("Collate copies",isOn:$collate) }
        }
    }
    func exportPDF() {
        guard let data = output, rendered == layout, !scanning else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "SimplePrint.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let gray = format.mono || monoOnly
        exporting = true
        busy = true
        error = ""
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let pdf = gray ? try grayscalePDF(data) : data
                try pdf.write(to:url,options:.atomic)
            } catch {
                DispatchQueue.main.async { self.error = error.localizedDescription }
            }
            DispatchQueue.main.async { exporting = false; busy = false }
        }
    }
    func submit(quick:PrintStyle? = nil) {
        guard !busy, !scanning, ready, copies > 0, rendered == layout, let existing = output, !name.isEmpty, name.lowercased() != "simpleprint" else { return }
        let queue = name
        let chosen = selected?.supported(quick ?? style) ?? style
        guard chosen.valid else { return }
        let format = chosen.applying(to:self.format)
        guard !exportOnly(format.paper) else {
            error = "This printer doesn’t list that paper size. Choose another size or save a PDF."
            return
        }
        let duplex = (FlipEdge(rawValue:chosen.edge) ?? .automatic).sides(twoSided:chosen.duplex,landscape:chosen.landscape)
        let quality = chosen.quality
        let input = bytes
        let rememberJob = UserDefaults.standard.bool(forKey:"remember")
        var args = ["-d",queue,"-n",String(copies),"-o","sides="+duplex]

        if copies > 1 { args += ["-o",collate ? "Collate=True" : "Collate=False"] }
        let selectedOptions = quick == nil ? selections : [:]
        let arguments = args
        busy = true
        DispatchQueue.global().async {
            do {
                guard livePrinters().contains(where:{$0.id == queue && $0.available}) else { throw Failure("Printer unavailable. Refresh and choose a printer.") }
                let data:Data
                if quick != nil {
                    data = try quickPrintPDF(input,format:format)
                } else { data = existing }
                let jobDriver = JobDriver(queue:queue)
                let driver = jobDriver.options
                let media = try PaperStock.media(format.paper,driver)
                var additional = ["-o","media="+media] + (try DeviceOption.arguments(selectedOptions,from:driver))
                additional += DeviceOption.qualityArgs(quality,driver)
                additional += DeviceOption.sidesArgs(duplex,driver)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
                try data.write(to:file,options:.withoutOverwriting)
                defer { try? FileManager.default.removeItem(at:file) }
                try run("/usr/bin/lp",arguments + additional + jobDriver.colorArguments(mono:format.mono) + [file.path])
                DispatchQueue.main.async {
                    if rememberJob && UserDefaults.standard.bool(forKey:"remember") { library.data.recent[queue] = chosen }
                    close()
                }
            } catch {
                DispatchQueue.main.async { self.error = error.localizedDescription; busy = false }
            }
        }
    }
}
