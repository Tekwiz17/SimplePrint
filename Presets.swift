import SwiftUI
import UniformTypeIdentifiers

struct PrintStyle:Codable,Equatable {
    var paper:String
    var landscape:Bool
    var mono:Bool
    var scale:Double
    var perSheet:Int
    var economy:Bool
    var duplex:Bool
    var edge:String
    var margins:SheetInsets?
    var quality:Int
    init(_ f:Format, duplex:Bool, edge:FlipEdge = .automatic, quality:Int = 0) {
        margins = f.margins == SheetInsets() ? nil : f.margins
        paper = f.paper; landscape = f.landscape; mono = f.mono; scale = f.scale
        perSheet = f.perSheet; economy = f.economy; self.duplex = duplex
        self.edge = edge.rawValue; self.quality = quality
    }
    var valid:Bool {
        PaperStock.find(paper)?.fits(margins ?? SheetInsets(),landscape:landscape) == true && [1,2,4,6,9,16].contains(perSheet) &&
        (10...200).contains(scale) && [0,3,4,5].contains(quality) && FlipEdge(rawValue:edge) != nil
    }
    func applying(to source:Format) -> Format {
        var result = source
        result.margins = margins ?? SheetInsets()
        result.paper = paper; result.landscape = landscape; result.mono = mono
        result.scale = scale; result.perSheet = perSheet; result.economy = economy
        return result
    }
    var summary:String {
        var parts = [PaperStock.find(paper)?.title ?? paper,landscape ? "Landscape" : "Portrait",mono ? "B&W" : "Color",duplex ? "Two-sided" : "One-sided"]
        if margins != nil { parts.append("Margins") }
        if perSheet > 1 { parts.append("\(perSheet) per side") }
        if scale != 100 { parts.append("\(Int(scale))%") }
        if economy { parts.append("Save ink") }
        if quality != 0 { parts.append([3:"Draft",4:"Normal",5:"High"][quality] ?? "") }
        return parts.joined(separator:" · ")
    }
}

struct SavedStyle:Codable,Identifiable {
    var id = UUID()
    var name:String
    var style:PrintStyle
}

struct StyleData:Codable {
    var entries:[SavedStyle] = []
    var defaults:[String:UUID] = [:]
    var recent:[String:PrintStyle] = [:]
    mutating func insert(_ name:String,_ style:PrintStyle) throws {
        let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard style.valid, !trimmed.isEmpty, trimmed.count <= 48,
              trimmed.rangeOfCharacter(from:.controlCharacters) == nil else { throw Failure("Use a name of 1–48 characters and valid print settings.") }
        guard !entries.contains(where:{$0.name.caseInsensitiveCompare(trimmed) == .orderedSame}) else { throw Failure("That name is already in use.") }
        guard entries.count < 200 else { throw Failure("The library holds 200 presets.") }
        entries.append(SavedStyle(name:trimmed,style:style))
    }
    mutating func delete(_ id:UUID) {
        defaults = defaults.filter{$0.value != id}
        entries.removeAll{$0.id == id}
    }
    func preferred(_ queue:String,remember:Bool) -> PrintStyle? {
        if let id = defaults[queue], let entry = entries.first(where:{$0.id == id}) { return entry.style }
        return remember ? recent[queue] : nil
    }
    mutating func merge(_ bytes:Data) throws {
        guard bytes.count <= 256*1024 else { throw Failure("Preset file exceeds 256 KB.") }
        let imported = try JSONDecoder().decode([SavedStyle].self,from:bytes)
        guard !imported.isEmpty, imported.count <= 200 else { throw Failure("Select a file with 1–200 presets.") }
        var copy = self
        for entry in imported {
            if copy.entries.contains(where:{$0.name.caseInsensitiveCompare(entry.name) == .orderedSame && $0.style == entry.style}) { continue }
            try copy.insert(entry.name,entry.style)
        }
        self = copy
    }
}

final class StyleLibrary:ObservableObject {
    static let shared = StyleLibrary()
    @Published var data:StyleData {
        didSet { if let bytes = try? JSONEncoder().encode(data) { UserDefaults.standard.set(bytes,forKey:"styleLibrary") } }
    }
    private init() {
        data = UserDefaults.standard.data(forKey:"styleLibrary").flatMap { try? JSONDecoder().decode(StyleData.self,from:$0) } ?? StyleData()
    }
}

struct PresetSettings:View {
    let printers:[Printer]
    @ObservedObject var library = StyleLibrary.shared
    @State private var note = ""
    @State private var removing:SavedStyle?
    @State private var creating = false
    @AppStorage("remember") var remember = false
    var body:some View {
        Section {
            Button("New Preset…",systemImage:"plus") { creating = true }
                .buttonStyle(.borderedProminent)
                .sheet(isPresented:$creating) { PresetComposer() }
            if library.data.entries.isEmpty {
                Text("Create a preset to reuse your print settings.").foregroundStyle(.secondary)
            }
            ForEach(library.data.entries) { item in
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.name).fontWeight(.medium)
                        Text(item.style.summary).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer()
                    Button { removing = item } label: { Image(systemName:"trash") }.help("Delete preset").accessibilityLabel("Delete "+item.name)
                }
            }
            HStack {
                Button("Import…",action:loadFile)
                Button("Export All…",action:saveFile).disabled(library.data.entries.isEmpty)
            }
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
        } header: { Text("Saved presets") }
        Section {
            Toggle("Remember settings per printer",isOn:$remember).toggleStyle(.switch)
            ForEach(printers) { p in
                let duplicates = printers.filter { $0.name == p.name }
                let unique = !p.connection.isEmpty && duplicates.filter { $0.connection == p.connection }.count == 1
                let label = duplicates.count == 1 ? p.name : p.name + " — " + (unique ? p.connection : p.id)
                Picker(label,selection:Binding<String>(get:{library.data.defaults[p.id]?.uuidString ?? ""},set:{library.data.defaults[p.id] = UUID(uuidString:$0)})) {
                    Text(remember ? "Last used or General" : "General").tag("")
                    ForEach(library.data.entries) { item in Text(item.name).tag(item.id.uuidString) }
                }
            }
            if !library.data.recent.isEmpty {
                Button("Forget last-used settings") { library.data.recent = [:] }
            }
        } header: { Text("Printer defaults") } footer: {
            Text("Assigned presets take priority. Imports include named presets only. Printer names, assignments and documents stay on this Mac.")
        }
        .alert("Delete preset?",isPresented:Binding(get:{removing != nil},set:{if !$0 { removing = nil }}),presenting:removing) { item in
            Button("Delete",role:.destructive) { library.data.delete(item.id) }
            Button("Cancel",role:.cancel) {}
        } message:{ item in Text("This also removes \(item.name) from printer defaults.") }
    }
    func loadFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK,let url = panel.url else { return }
        do {
            let before = library.data.entries.count
            let file = try FileHandle(forReadingFrom:url)
            defer { try? file.close() }
            try library.data.merge(file.read(upToCount:262145) ?? Data())
            note = "Added \(library.data.entries.count-before) presets."
        } catch { note = error.localizedDescription }
    }
    func saveFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SimplePrint-Presets.json"
        guard panel.runModal() == .OK,let url = panel.url else { return }
        do {
            try JSONEncoder().encode(library.data.entries).write(to:url,options:.atomic)
            note = "Saved \(url.lastPathComponent)"
        } catch { note = error.localizedDescription }
    }
}


private struct PresetComposer:View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var layout = Format.preferred()
    @State private var duplex = UserDefaults.standard.bool(forKey:"duplex")
    @State private var flip = FlipEdge.automatic
    @State private var quality = 0
    @State private var issue = ""
    @FocusState private var editingName:Bool
    var body:some View {
        VStack(spacing:0) {
            Text("New Preset").font(.title2.weight(.semibold)).padding(.top,18)
            Form {
                TextField("Name",text:$name,prompt:Text("School handouts")).focused($editingName)
                Section {
                    ChoiceRow(title:"Layout",first:"Portrait",second:"Landscape",value:$layout.landscape)
                    ChoiceRow(title:"Color",first:"Black & white",second:"Color",value:Binding(get:{ !layout.mono },set:{layout.mono = !$0}))
                    ChoiceRow(title:"Sides",first:"One-sided",second:"Two-sided",value:$duplex)
                    Toggle("Save ink",isOn:$layout.economy)
                    PaperPicker(paper:$layout.paper,landscape:layout.landscape)
                }
                DisclosureGroup("Advanced") {
                    if duplex {
                        Picker("Flip on",selection:$flip) {
                            Text("Automatic").tag(FlipEdge.automatic)
                            Text("Long edge").tag(FlipEdge.long)
                            Text("Short edge").tag(FlipEdge.short)
                        }
                    }
                    Picker("Pages per sheet",selection:$layout.perSheet) {
                        ForEach([1,2,4,6,9,16],id:\.self) { Text(String($0)).tag($0) }
                    }
                    Slider(value:$layout.scale,in:10...200,step:1) { Text("Scale · \(Int(layout.scale))%") }
                    MarginEditor(margins:$layout.margins)
                    Picker("Quality",selection:$quality) {
                        Text("Printer default").tag(0)
                        Text("Draft").tag(3)
                        Text("Normal").tag(4)
                        Text("High").tag(5)
                    }
                }
            }.formStyle(.grouped)
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        try StyleLibrary.shared.data.insert(name,PrintStyle(layout,duplex:duplex,edge:flip,quality:quality))
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(16)
        }.frame(width:430,height:470).onAppear { editingName = true }
    }
}
