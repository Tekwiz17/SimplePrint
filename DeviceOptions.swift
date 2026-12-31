import SwiftUI

// IDs are stable across presets. Map them to the installed queue's spelling at submission.
struct PaperStock:Identifiable {
    let id:String
    let title:String
    let dimensions:String
    let size:CGSize
    let aliases:[String]
    init(_ id:String,_ title:String,_ dimensions:String,_ w:Int,_ h:Int,_ aliases:[String]) {
        self.id = id
        self.title = title
        self.dimensions = dimensions
        self.size = CGSize(width:w,height:h)
        self.aliases = [id]+aliases
    }
    static let all:[Self] = [
        .init("Letter","US Letter","8.5 × 11 in",612,792,["na_letter_8.5x11in","USLetter"]),
        .init("Legal","US Legal","8.5 × 14 in",612,1008,["na_legal_8.5x14in","USLegal"]),
        .init("Tabloid","Tabloid","11 × 17 in",792,1224,["na_ledger_11x17in","11x17","na_tabloid_11x17in"]),
        .init("Executive","Executive","7.25 × 10.5 in",522,756,["na_executive_7.25x10.5in"]),
        .init("Statement","Statement","5.5 × 8.5 in",396,612,["na_invoice_5.5x8.5in","HalfLetter"]),
        .init("A3","A3","297 × 420 mm",842,1191,["iso_a3_297x420mm"]),
        .init("A4","A4","210 × 297 mm",595,842,["iso_a4_210x297mm"]),
        .init("A5","A5","148 × 210 mm",420,595,["iso_a5_148x210mm"]),
        .init("A6","A6","105 × 148 mm",298,420,["iso_a6_105x148mm"]),
        .init("B5","JIS B5","182 × 257 mm",516,729,["jis_b5_182x257mm","JISB5"]),
        .init("ISOB5","ISO B5","176 × 250 mm",499,709,["iso_b5_176x250mm"]),
        .init("4x6","Photo 4 × 6","4 × 6 in",288,432,["na_index-4x6_4x6in","Photo4x6"]),
        .init("5x7","Photo 5 × 7","5 × 7 in",360,504,["na_5x7_5x7in","Photo5x7"]),
        .init("8x10","Photo 8 × 10","8 × 10 in",576,720,["na_govt-letter_8x10in","Photo8x10"]),
        .init("Env10","Envelope #10","4.125 × 9.5 in",297,684,["na_number-10_4.125x9.5in","COM10"]),
        .init("EnvDL","Envelope DL","110 × 220 mm",312,624,["iso_dl_110x220mm","DL"]),
        .init("EnvC5","Envelope C5","162 × 229 mm",459,649,["iso_c5_162x229mm","C5"])
    ]
    static func find(_ id:String) -> Self? {
        if let known = all.first(where:{$0.id == id}) { return known }
        guard id.hasPrefix("Custom.") else { return nil }
        let parts = id.dropFirst(7).components(separatedBy:"x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]),
              (36...1728).contains(w), (w...2592).contains(h), id == "Custom.\(w)x\(h)" else { return nil }
        return Self(id,"Custom",String(format:"%.5g × %.5g in",Double(w)/72,Double(h)/72),w,h,[])
    }
    static func customAllowed(_ options:[DeviceOption]) -> Bool {
        options.contains { $0.title == "Paper size" && $0.values.contains("Custom.WIDTHxHEIGHT") }
    }
    static func key(_ text:String) -> String {
        text.lowercased().replacingOccurrences(of:"×",with:"x").filter { !$0.isWhitespace }
    }
    func driverName(_ options:[DeviceOption]) -> String? {
        guard let list = options.first(where:{$0.title == "Paper size"}) else { return nil }
        return list.values.first { token in aliases.contains { $0.lowercased() == token.lowercased() } }
    }
    static func media(_ id:String,_ options:[DeviceOption]) throws -> String {
        guard let stock = find(id) else { throw Failure("Choose a valid paper size.") }
        if id.hasPrefix("Custom.") {
            guard customAllowed(options) else { throw Failure("This driver doesn’t report custom paper support. Save a PDF or choose a listed size.") }
            return id
        }
        if let token = stock.driverName(options) { return token }
        if all.contains(where:{$0.driverName(options) != nil}) {
            throw Failure("This printer doesn’t list "+stock.title+". Choose another size in Advanced or save a PDF.")
        }
        return id
    }
    func fits(_ margins:SheetInsets,landscape:Bool) -> Bool {
        let w = landscape ? size.height : size.width
        let h = landscape ? size.width : size.height
        return margins.valid && (margins.left+margins.right)*72 < w && (margins.top+margins.bottom)*72 < h
    }
}

struct PaperPicker:View {
    @Binding var paper:String
    var options:[DeviceOption] = []
    var landscape = false
    var queue = ""
    @State private var open = false
    @State private var query = ""
    @State private var adding = false
    @State private var width = ""
    @State private var height = ""
    @State private var label = ""
    @State private var metric = false
    @State private var names = [String:String]()
    @State private var stars = [String]()
    @FocusState private var searching:Bool
    private var scope:String { queue.isEmpty ? "general" : "printer."+queue }
    private var storage:String { "paperNames."+scope }
    private var favorites:String { "paperStars."+scope }
    private var items:[PaperStock] {
        var custom = names.keys.sorted().compactMap { PaperStock.find($0) }
        if paper.hasPrefix("Custom."), names[paper] == nil, let item = PaperStock.find(paper) { custom.append(item) }
        return custom + PaperStock.all
    }
    private func pdf(_ item:PaperStock) -> Bool {
        if queue.isEmpty { return false }
        if item.id.hasPrefix("Custom.") { return !PaperStock.customAllowed(options) }
        return item.driverName(options) == nil && PaperStock.all.contains { $0.driverName(options) != nil }
    }
    private var results:[PaperStock] {
        let key = PaperStock.key(query)
        let found = items.filter { item in
            let text = [names[item.id] ?? "",item.id,item.title,item.dimensions].joined(separator:" ")
            return key.isEmpty || PaperStock.key(text).contains(key)
        }
        return found.sorted { rank($0) < rank($1) }
    }
    private func rank(_ item:PaperStock) -> Int {
        (pdf(item) ? 2 : 0) + (stars.contains(item.id) ? 0 : 1)
    }
    private var custom:PaperStock? {
        func points(_ text:String) -> Int? {
            guard let n = Double(text.replacingOccurrences(of:",",with:".")), n > 0, n <= 920 else { return nil }
            return Int((n*72/(metric ? 25.4 : 1)).rounded())
        }
        guard let w = points(width), let h = points(height) else { return nil }
        return PaperStock.find("Custom.\(w)x\(h)")
    }
    private func load() {
        names = UserDefaults.standard.dictionary(forKey:storage) as? [String:String] ?? [:]
        stars = UserDefaults.standard.stringArray(forKey:favorites) ?? []
    }
    private func row(_ item:PaperStock) -> some View {
        let starred = stars.contains(item.id)
        let title = names[item.id] ?? item.title
        return HStack(spacing:6) {
            Button {
                paper = item.id
                open = false
            } label: {
                HStack(spacing:10) {
                    Image(systemName:"checkmark").foregroundStyle(Color.accentColor).opacity(item.id == paper ? 1 : 0).frame(width:16)
                    RoundedRectangle(cornerRadius:2).strokeBorder(.secondary)
                        .frame(width:24*item.size.width/item.size.height,height:24).frame(width:24)
                    VStack(alignment:.leading,spacing:2) {
                        Text(title).lineLimit(1)
                        Text(item.dimensions).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if pdf(item) { Text("PDF only").font(.caption).foregroundStyle(.secondary) }
                }.frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
            }.help(title).accessibilityValue(item.id == paper ? "Selected" : "")
            Button {
                if starred { stars.removeAll { $0 == item.id } } else { stars.append(item.id) }
                UserDefaults.standard.set(stars,forKey:favorites)
            } label: {
                Image(systemName:starred ? "star.fill" : "star")
                    .foregroundStyle(starred ? Color.orange : Color.secondary)
                    .frame(width:32,height:40).contentShape(Rectangle())
            }.accessibilityLabel((starred ? "Unfavorite " : "Favorite ")+title)
        }.buttonStyle(.plain).padding(.leading,10).padding(.trailing,4)
        .frame(maxWidth:.infinity).frame(height:50)
        .background(Color.accentColor.opacity(item.id == paper ? 0.12 : 0),in:RoundedRectangle(cornerRadius:10))
        .contextMenu {
            if names[item.id] != nil {
                Button("Remove Saved Size",role:.destructive) {
                    names.removeValue(forKey:item.id)
                    stars.removeAll { $0 == item.id }
                    UserDefaults.standard.set(names,forKey:storage)
                    UserDefaults.standard.set(stars,forKey:favorites)
                }
            }
        }
    }
    private var editor:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Custom paper").font(.headline)
            TextField("Name",text:$label)
            Picker("Units",selection:$metric) {
                Text("Inches").tag(false)
                Text("Millimeters").tag(true)
            }.pickerStyle(.segmented)
            .onChange(of:metric) { _,useMM in
                func convert(_ raw:String) -> String {
                    guard let number = Double(raw.replacingOccurrences(of:",",with:".")), number.isFinite else { return raw }
                    return String(format:"%.7g",useMM ? number*25.4 : number/25.4)
                }
                width = convert(width)
                height = convert(height)
            }
            HStack {
                TextField("Width",text:$width)
                Text("×")
                TextField("Height",text:$height)
            }
            Text(metric ? "Enter the short side first. 12.7–609.6 mm wide, up to 914.4 mm tall." : "Enter the short side first. 0.5–24 in wide, up to 36 in tall.").font(.caption).foregroundStyle(.secondary)
            if !queue.isEmpty && !PaperStock.customAllowed(options) {
                Text("This printer doesn’t list custom sizes. You can still save a PDF.").font(.callout)
            }
            HStack {
                Button("Back") { adding = false; searching = true }
                Spacer()
                Button(custom.flatMap { names[$0.id] } == nil ? "Save & Use" : "Update & Use") {
                    guard let item = custom else { return }
                    names[item.id] = String(label.trimmingCharacters(in:.whitespacesAndNewlines).prefix(64))
                    UserDefaults.standard.set(names,forKey:storage)
                    paper = item.id
                    open = false
                }.buttonStyle(.borderedProminent).disabled(custom == nil || label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }
    }
    var body:some View {
        let stock = PaperStock.find(paper) ?? PaperStock.all[0]
        LabeledContent("Paper size") {
            Button {
                load()
                query = ""; adding = false; width = ""; height = ""; label = ""
                open = true
            } label: {
                HStack {
                    VStack(alignment:.leading,spacing:2) {
                        Text(names[paper] ?? stock.title).lineLimit(1)
                        Text(stock.dimensions).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName:"chevron.down").foregroundStyle(.secondary)
                }.padding(.horizontal,10).frame(width:188,height:42)
                .background(.quaternary,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Paper size, "+(names[paper] ?? stock.title))
            .popover(isPresented:$open) {
                VStack(spacing:10) {
                    if adding { editor } else {
                        HStack {
                            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                            TextField("Search sizes or dimensions",text:$query).textFieldStyle(.plain).focused($searching)
                            if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search") }
                        }.padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                        ScrollView {
                            LazyVStack(alignment:.leading,spacing:2) {
                                let matches = results
                                ForEach(matches.filter { !pdf($0) }) { row($0) }
                                let export = matches.filter { pdf($0) }
                                if !export.isEmpty {
                                    Text("PDF export only").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(8)
                                    ForEach(export) { row($0) }
                                }
                            }
                        }.id(query).frame(height:300).overlay { if results.isEmpty { Text("No matching sizes").foregroundStyle(.secondary) } }
                        Divider()
                        Button("Custom Size…",systemImage:"plus") { adding = true }.buttonStyle(.link)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.padding(14).frame(width:356).onAppear { searching = true }.onExitCommand { open = false }
            }
        }.onChange(of:scope,initial:true) { _,_ in load() }
    }
}

// Read the selected queue once at submission. Keep color out of the
// editable driver menu so there is only one source of truth per job.
struct JobDriver {
    let options:[DeviceOption]
    private let report:String

    init(queue:String) {
        self.init(report:(try? run("/usr/bin/lpoptions",["-p",queue,"-l"])) ?? "",profile:DriverProfile(queue:queue))
    }
    init(report:String,profile:DriverProfile = DriverProfile(ppd:"")) {
        self.report = report
        options = DeviceOption.parse(report,profile:profile)
    }

    func colorArguments(mono:Bool) -> [String] {
        let color = ["rgb","srgb","color","fullcolor","cmyk","adobergb","devicergb","rgba","colorprint","printascolor"]
        let gray = ["gray","grey","grayscale","greyscale","mono","monochrome","black","blackonly","blackandwhite","k","grayscaleprint","printasgrayscale"]
        var args = ["-o",mono ? "print-color-mode=monochrome" : "print-color-mode=color"]
        var seen = Set<String>()
        for line in report.split(separator:"\n") {
            guard let colon = line.range(of:": ")?.lowerBound ?? line.firstIndex(of:":"),
                  let raw = line[..<colon].split(separator:"/").first else { continue }
            let key = raw.trimmingCharacters(in:.whitespaces)
            let id = key.lowercased()
            let candidates:[String]
            switch id {
            case "epij_ink_": candidates = mono ? ["0","mono"] : ["1","color"]
            case "cnijgrayscale","hppjlcolorasgray","grayscale","printasgrayscale","blackonly":
                candidates = mono ? ["1","true","yes","on"] : ["0","false","no","off"]
            case "colormodel","colormode","ink","brmonocolor","cncolormode","hpcolormode","xroutputcolor","selectcolor","outputmode","brprintquality":
                candidates = mono ? gray : color
            default: continue
            }
            let values = line[line.index(after:colon)...].split(whereSeparator:{$0.isWhitespace}).map {
                String($0.dropFirst($0.first == "*" ? 1 : 0))
            }
            // Only use dual-purpose keys when they actually select ink or color.
            if ["ink","brprintquality","outputmode"].contains(id) {
                let choices = Set(values.map { $0.lowercased() })
                guard !choices.isDisjoint(with:gray), !choices.isDisjoint(with:color) else { continue }
            }
            guard seen.insert(id).inserted else { continue }
            for candidate in candidates {
                if let match = values.first(where:{$0.lowercased() == candidate}) {
                    args += ["-o",key+"="+match]
                    break
                }
            }
        }
        if report.isEmpty { args += ["-o",mono ? "ColorModel=Gray" : "ColorModel=RGB"] }
        return args
    }
}

struct DeviceOption:Identifiable {
    let id:String
    let title:String
    let values:[String]
    let standard:String?
    var captions:[String:String] = [:]
    static let labels = [
        "epij_silt":"Quiet Mode","quietmode":"Quiet Mode","silentmode":"Quiet Mode","quietprintmode":"Quiet Mode","brquietmode":"Quiet Mode",
        "epij_bdls":"Borderless","borderless":"Borderless","borderlessprinting":"Borderless",
        "epij_qual":"Driver quality","epij_medi":"Paper type","duplex":"Binding","epij_dbsidbin":"Binding",

        "pagesize":"Paper size","media-size":"Paper size","media":"Paper size","pageregion":"Paper size",
        "hpinputslot":"Paper source","brinputslot":"Paper source","epsoninputslot":"Paper source","efinputslot":"Paper source","cnpapersource":"Paper source","input-tray":"Paper source",
        "mediatype":"Paper type","media-type":"Paper type","brmediatype":"Paper type","cnmediatype":"Paper type","efmediatype":"Paper type",
        "inputslot":"Paper source","media-source":"Paper source","brpapersource":"Paper source","cnfeed":"Paper source","papersource":"Paper source",
        "resolution":"Resolution","printer-resolution":"Resolution","brresolution":"Resolution",
        "outputbin":"Output tray","output-bin":"Output tray","tonersave":"Save toner","brtonersave":"Save toner","cnuseeconomy":"Economy mode",
        "hpeconomode":"Economy mode","economode":"Economy mode",
        "printquality":"Driver quality","cupsprintquality":"Driver quality","brquality":"Driver quality","cnquality":"Driver quality","hpprintquality":"Driver quality","efquality":"Driver quality"
    ]
    static func parse(_ text:String,profile:DriverProfile = DriverProfile(ppd:"")) -> [DeviceOption] {
        var found = [DeviceOption]()
        for line in text.split(separator:"\n") {
            guard let colon = line.range(of:": ")?.lowerBound ?? line.firstIndex(of:":"),
                  let raw = line[..<colon].split(separator:"/").first else { continue }
            let key = raw.trimmingCharacters(in:.whitespaces)
            guard let label = labels[key.lowercased()], !found.contains(where:{$0.title == label}) else { continue }
            var values = [String]()
            var standard:String?
            for word in line[line.index(after:colon)...].split(whereSeparator:{$0.isWhitespace}) {
                let value = String(word.dropFirst(word.first == "*" ? 1 : 0))
                guard value.range(of:"^[A-Za-z0-9_+.-]{1,100}$",options:.regularExpression) != nil,
                      (!value.hasPrefix("Custom.") || (label == "Paper size" && value == "Custom.WIDTHxHEIGHT")), !values.contains(value) else { continue }
                if word.first == "*" { standard = value }
                values.append(value)
            }
            var captions = [String:String]()
            for value in values {
                let token = (key+" "+value).lowercased()
                captions[value] = profile.names[token]
                if key == "MediaType" && captions[value] == nil { captions[value] = profile.names["epij_medi "+value.lowercased()] }
            }
            if ["Quiet Mode","Borderless"].contains(label) {
                var binary = [String:String]()
                for value in values {
                    let title = (captions[value] ?? value).lowercased()
                    if ["on","true","yes","enabled","enable"].contains(title) { binary[value] = "On" }
                    if ["off","false","no","disabled","disable"].contains(title) { binary[value] = "Off" }
                }
                guard binary.count == 2, Set(binary.values).count == 2 else { continue }
                values = values.filter { binary[$0] != nil }.sorted { binary[$0]! < binary[$1]! }
                captions = binary
            }
            if label == "Paper type" || label == "Driver quality" {
                values = values.filter { Int($0) == nil || Int(captions[$0] ?? $0) == nil }
            }
            if values.count > 1 || (!values.isEmpty && ["Paper source","Paper size"].contains(label)) { found.append(DeviceOption(id:key,title:label,values:values,standard:standard,captions:captions)) }
        }
        return found.sorted{$0.title < $1.title}
    }
    static func read(_ name:String) throws -> [DeviceOption] {
        parse(try run("/usr/bin/lpoptions",["-p",name,"-l"]),profile:DriverProfile(queue:name))
    }
    static func arguments(_ selection:[String:String], from options:[DeviceOption]) throws -> [String] {
        var args = [String]()
        for key in selection.keys.sorted() {
            guard let value = selection[key], !value.isEmpty else { continue }
            guard options.contains(where:{$0.id == key && $0.values.contains(value)}) else {
                throw Failure("Printer options changed. Refresh the driver options and try again.")
            }
            args += ["-o",key+"="+value]
        }
        return args
    }
    static func display(_ raw:String) -> String {
        if ["auto","autoselect","automatic"].contains(raw.lowercased()) { return "Automatic" }
        return raw.replacingOccurrences(of:"_",with:" ").replacingOccurrences(of:"-",with:" ")
            .replacingOccurrences(of:"([a-zA-Z])([0-9])",with:"$1 $2",options:.regularExpression).replacingOccurrences(of:"([a-z])([A-Z])",with:"$1 $2",options:.regularExpression)
    }
}

// Reopening Advanced can show the last successful result immediately.
 // Always reconcile with a fresh read. Job submission verifies the driver separately.
@MainActor private enum RecentDriver {
    static var last:(queue:String,time:TimeInterval,options:[DeviceOption])?
}

struct DeviceControls:View {
    let queue:String
    @Binding var paper:String
    let landscape:Bool
    @Binding var selections:[String:String]
    @Binding var quality:Int
    let report:(String,Set<String>) -> Void
    @State private var options = [DeviceOption]()
    @State private var pending = true
    @State private var refresh = UUID()
    @State private var problem = ""

    private func picker(_ item:DeviceOption,_ title:String) -> some View {
        Picker(title,selection:Binding(get:{selections[item.id] ?? ""},set:{ value in
            if value.isEmpty { selections.removeValue(forKey:item.id) }
            else {
                selections[item.id] = value
                if item.title == "Resolution" {
                    quality = 0
                    selections = selections.filter { DeviceOption.labels[$0.key.lowercased()] != "Driver quality" }
                }
            }
        })) {
            Text(item.standard.flatMap { item.values.contains($0) ? $0 : nil }.map { "Default · "+item.name($0) } ?? "Printer default").tag("")
            ForEach(item.values,id:\.self) { value in Text(item.name(value)).tag(value) }
        }
    }
    private var qualityPicker:some View {
        let driver = options.first { $0.title == "Driver quality" }
        let choice = Binding<String>(get:{
            if let driver, let raw = selections[driver.id] { return "driver."+raw }
            return String(quality)
        },set:{ tag in
            selections = selections.filter { !["Resolution","Driver quality"].contains(DeviceOption.labels[$0.key.lowercased()] ?? "") }
            quality = Int(tag) ?? 0
            if let driver, tag.hasPrefix("driver.") {
                selections[driver.id] = String(tag.dropFirst(7))
            }
        })
        return Picker("Quality",selection:choice) {
            Text("Printer default").tag("0")
            Text("Draft").tag("3")
            Text("Normal").tag("4")
            Text("High").tag("5")
            if let driver {
                let extra = driver.values.filter { value in
                    ![3,4,5].contains { DeviceOption.qualityArgs($0,[driver]).last == driver.id+"="+value }
                }
                if !extra.isEmpty {
                    Divider()
                    ForEach(extra,id:\.self) { value in Text(driver.name(value)).tag("driver."+value) }
                }
            }
        }
    }
    var body:some View {
        let extra = options.filter { !["Paper source","Paper size","Quiet Mode","Borderless","Binding","Driver quality"].contains($0.title) }
        VStack(alignment:.leading,spacing:12) {
            PaperPicker(paper:$paper,options:options,landscape:landscape,queue:queue)
            let source = options.first(where:{$0.title == "Paper source"})
            if let tray = source, tray.values.count > 1 {
                picker(tray,"Paper tray")
            } else {
                let label = source.flatMap { tray in tray.values.first.map { tray.name($0) } } ?? (pending ? "Checking…" : "Printer default")
                Picker("Paper tray",selection:.constant(label)) { Text(label).tag(label) }
                    .disabled(pending).help(source == nil ? "The driver chooses the paper tray." : "Only one tray is available.")
            }
            qualityPicker
            if let media = extra.first(where:{$0.title == "Paper type"}) { picker(media,media.title) }
            ForEach(options.filter { ["Quiet Mode","Borderless"].contains($0.title) }) { item in
                HStack {
                    Text(item.title).frame(width:86,alignment:.leading)
                    Picker(item.title,selection:Binding<String>(get:{selections[item.id] ?? ""},set:{ value in
                    selections[item.id] = value.isEmpty ? nil : value
                })) {
                    Text("Default").tag("")
                    ForEach(item.values,id:\.self) { value in Text(item.name(value)).tag(value) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.regular)
                }
                if let value = selections[item.id], item.name(value) == "On" {
                    Text(item.title == "Quiet Mode" ? "Printing may take longer." : "Use a supported paper size and type. Edges may be cropped.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            ForEach(extra.filter { $0.title != "Paper type" }) { item in picker(item,item.title) }
            HStack {
                Button("Reset Driver Options") { selections = [:]; quality = 0 }
                    .disabled(selections.isEmpty && quality == 0).help("Restore the driver defaults for this job. Page edits stay intact.")
                Spacer()
                if pending { ProgressView().controlSize(.small) }
                Button { refresh = UUID() } label: { Image(systemName:"arrow.clockwise") }
                    .help("Refresh printer options").accessibilityLabel("Refresh printer options").disabled(pending)
            }.buttonStyle(.borderless)
            if !pending && !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(.secondary) }
        }.task(id:refresh) {
            pending = true
            if options.isEmpty, let cached = RecentDriver.last, cached.queue == queue,
               ProcessInfo.processInfo.systemUptime - cached.time < 60 { options = cached.options }
            let result = await Task.detached(priority:.utility) { try? DeviceOption.read(queue) }.value
            guard !Task.isCancelled else { return }
            problem = result == nil ? "Couldn’t read the driver. Try refreshing." : ""
            if let result {
                RecentDriver.last = (queue,ProcessInfo.processInfo.systemUptime,result)
                options = result
                let kept = selections.filter { entry in result.contains { $0.id == entry.key && $0.values.contains(entry.value) } }
                if kept != selections {
                    selections = kept
                    problem = "Unavailable options were reset. Review before printing."
                }
            } else {
                options = []
                if RecentDriver.last?.queue == queue { RecentDriver.last = nil }
                report(queue,[])
                pending = false
                return
            }
            var supported = Set(PaperStock.all.filter { $0.driverName(options) != nil }.map(\.id))
            if supported.isEmpty { supported = Set(PaperStock.all.map(\.id)) }
            if PaperStock.customAllowed(options) { supported.insert("Custom") }
            report(queue,supported)
            pending = false
        }
    }
}

enum ServiceAction:String,CaseIterable,Identifiable {
    case clean = "Clean", test = "PrintSelfTestPage", levels = "ReportLevels"
    var id:String { rawValue }
    var command:String { "#CUPS-COMMAND\n" + (self == .clean ? "Clean all" : rawValue) + "\n" }
    var title:String {
        switch self {
        case .clean: return "Clean Printhead"
        case .test: return "Print Self-Test"
        case .levels: return "Refresh Supply Levels"
        }
    }
    var detail:String {
        switch self {
        case .clean: return "Cleaning uses ink. Leave the printer on until it finishes."
        case .test: return "Load plain paper. The printer chooses the test pattern."
        case .levels: return "Ask the printer for updated ink or toner levels."
        }
    }
}

struct DriverProfile {
    var names = [String:String]()
    var commands = Set<String>()
    var filter = false
    var actions:[ServiceAction] { filter ? ServiceAction.allCases.filter { commands.contains($0.rawValue.lowercased()) } : [] }

    init(queue:String) {
        guard !queue.isEmpty, queue.lowercased() != "simpleprint",
              !queue.contains("/"), !queue.contains("..") else { self.init(ppd:""); return }
        var data = try? Data(contentsOf:URL(fileURLWithPath:"/etc/cups/ppd/"+queue+".ppd"))
        if data == nil, let path = sp_ppd_copy(queue) {
            defer { unlink(path); free(path) }
            data = try? Data(contentsOf:URL(fileURLWithPath:String(cString:path)))
        }
        self.init(ppd:data.flatMap { String(data:$0,encoding:.utf8) ?? String(data:$0,encoding:.isoLatin1) } ?? "")
    }
    init(ppd:String) {
        for line in ppd.split(whereSeparator:{$0.isNewline}) where line.first == "*" {
            guard let colon = line.firstIndex(of:":") else { continue }
            let key = String(line[line.index(after:line.startIndex)..<colon])
            let value = line[line.index(after:colon)...].trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\"")))
            switch key {
            case "cupsCommands":
                commands.formUnion(value.lowercased().split(whereSeparator:{$0.isWhitespace || $0 == ","}).map(String.init))
            case "cupsFilter","cupsFilter2":
                if value.hasPrefix("application/vnd.cups-command ") { filter = true }
            default:
                guard let slash = key.firstIndex(of:"/") else { continue }
                let token = String(key[..<slash]).lowercased()
                let label = String(key[key.index(after:slash)...]).trimmingCharacters(in:.whitespaces)
                if token.contains(" "), !label.isEmpty { names[token] = label }
            }
        }
    }
}

extension DeviceOption {
    func name(_ value:String) -> String { captions[value] ?? Self.display(value) }
    func match(_ words:[String]) -> String? {
        for word in words {
            if let value = values.first(where:{ name($0).lowercased() == word || $0.lowercased() == word }) { return value }
        }
        return nil
    }
    static func qualityArgs(_ level:Int,_ options:[DeviceOption]) -> [String] {
        guard let words = [3:["draft","fast","economy"],4:["normal","standard","normal quality"],5:["high","best","fine","high quality"]][level] else { return [] }
        var args = ["-o","print-quality="+String(level)]
        if let item = options.first(where:{$0.title == "Driver quality"}), let value = item.match(words) {
            args += ["-o",item.id+"="+value]
        }
        return args
    }
    static func sidesArgs(_ sides:String,_ options:[DeviceOption]) -> [String] {
        let words = sides == "one-sided" ? ["none","off","simplex"] :
            (sides == "two-sided-long-edge" ? ["duplexnotumble","long edge","long-edge binding"] : ["duplextumble","short edge","short-edge binding"])
        guard let item = options.first(where:{$0.title == "Binding"}), let value = item.match(words) else { return [] }
        return ["-o",item.id+"="+value]
    }
}
