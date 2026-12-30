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
    static func find(_ id:String) -> Self? { all.first { $0.id == id } }
    func driverName(_ options:[DeviceOption]) -> String? {
        guard let list = options.first(where:{$0.title == "Paper size"}) else { return nil }
        return list.values.first { token in aliases.contains { $0.lowercased() == token.lowercased() } }
    }
    static func media(_ id:String,_ options:[DeviceOption]) throws -> String {
        guard let stock = find(id) else { throw Failure("Choose a valid paper size.") }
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
    var body:some View {
        let sizes = PaperStock.all
        let recognized = sizes.filter { $0.driverName(options) != nil }
        let stock = PaperStock.find(paper) ?? sizes[0]
        VStack(alignment:.leading,spacing:5) {
            Picker("Paper size",selection:$paper) {
                if recognized.isEmpty {
                    ForEach(sizes) { item in Text(item.title).tag(item.id) }
                } else {
                    ForEach(recognized) { item in Text(item.title).tag(item.id) }
                    if recognized.count < sizes.count {
                        Section("Other sizes · PDF only") {
                            ForEach(sizes.filter { $0.driverName(options) == nil }) { item in Text(item.title).tag(item.id) }
                        }
                    }
                }
            }
            HStack(spacing:6) {
                let ratio = stock.size.width/stock.size.height
                RoundedRectangle(cornerRadius:1).strokeBorder(.secondary,lineWidth:1)
                    .frame(width:landscape ? 14 : 14*ratio,height:landscape ? 14*ratio : 14)
                    .frame(width:16,height:16).accessibilityHidden(true)
                Text(stock.dimensions).monospacedDigit()
                if !recognized.isEmpty && stock.driverName(options) == nil { Text("· PDF only") }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}


struct DeviceOption:Identifiable {
    let id:String
    let title:String
    let values:[String]
    let standard:String?
    static let labels = [
        "pagesize":"Paper size","media-size":"Paper size","media":"Paper size","pageregion":"Paper size",
        "hpinputslot":"Paper source","brinputslot":"Paper source","epsoninputslot":"Paper source","efinputslot":"Paper source","cnpapersource":"Paper source","input-tray":"Paper source",
        "mediatype":"Paper type","media-type":"Paper type","brmediatype":"Paper type","cnmediatype":"Paper type","efmediatype":"Paper type",
        "inputslot":"Paper source","media-source":"Paper source","brpapersource":"Paper source","cnfeed":"Paper source","papersource":"Paper source",
        "resolution":"Resolution","printer-resolution":"Resolution","brresolution":"Resolution",
        "outputbin":"Output tray","output-bin":"Output tray","tonersave":"Save toner","brtonersave":"Save toner","cnuseeconomy":"Economy mode",
        "hpeconomode":"Economy mode","economode":"Economy mode",
        "printquality":"Driver quality","cupsprintquality":"Driver quality","brquality":"Driver quality","cnquality":"Driver quality","hpprintquality":"Driver quality","efquality":"Driver quality"
    ]
    static func parse(_ text:String) -> [DeviceOption] {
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
                      !value.hasPrefix("Custom."), !values.contains(value) else { continue }
                if word.first == "*" { standard = value }
                values.append(value)
            }
            if values.count > 1 || (!values.isEmpty && ["Paper source","Paper size"].contains(label)) { found.append(DeviceOption(id:key,title:label,values:values,standard:standard)) }
        }
        return found.sorted{$0.title < $1.title}
    }
    static func read(_ name:String) throws -> [DeviceOption] {
        parse(try run("/usr/bin/lpoptions",["-p",name,"-l"]))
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
                if item.title == "Driver quality" || item.title == "Resolution" { quality = 0 }
            }
        })) {
            Text(item.standard.map { "Default · "+DeviceOption.display($0) } ?? "Printer default").tag("")
            ForEach(item.values,id:\.self) { value in Text(DeviceOption.display(value)).tag(value) }
        }
    }
    var body:some View {
        let extra = options.filter { !["Paper source","Paper size"].contains($0.title) }
        VStack(alignment:.leading,spacing:12) {
            PaperPicker(paper:$paper,options:options,landscape:landscape)
            if let tray = options.first(where:{$0.title == "Paper source"}) {
                picker(tray,"Paper tray")
            } else {
                LabeledContent("Paper tray",value:pending ? "Checking…" : "Printer default")
                    .foregroundStyle(.secondary).help("This driver hasn’t reported selectable input trays.")
            }
            HStack {
                Text("Driver options").font(.subheadline.weight(.medium))
                Spacer()
                if pending { ProgressView().controlSize(.small) }
                Button { selections = [:]; refresh = UUID() } label: { Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.borderless).help("Reset and refresh printer options")
                    .accessibilityLabel("Reset and refresh printer options").disabled(pending)
            }
            if !pending && !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(.secondary) }
            ForEach(extra) { item in picker(item,item.title) }
        }.task(id:refresh) {
            pending = true
            let result = await Task.detached(priority:.utility) { try? DeviceOption.read(queue) }.value
            guard !Task.isCancelled else { return }
            problem = result == nil ? "Couldn’t read the driver. Try refreshing." : ""
            options = result ?? []
            report(queue,Set(PaperStock.all.filter { $0.driverName(options) != nil }.map(\.id)))
            pending = false
        }
    }
}
