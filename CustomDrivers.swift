import SwiftUI
import UniformTypeIdentifiers

struct LocalPPD:Codable,Identifiable {
    let id:UUID
    let name:String
    let make:String
    let model:String
    let file:Data
    var key:String { "custom:"+id.uuidString }
    var detail:String { [make,model].filter { !$0.isEmpty }.joined(separator:" ") }
    static func validate(_ data:Data) throws {
        guard data.count <= 2_000_000, !data.contains(0),
              let source = String(data:data,encoding:.isoLatin1), source.hasPrefix("*PPD-Adobe:"),
              source.contains("*ModelName:"), source.contains("*PageSize ") else {
            throw Failure("Choose an uncompressed printer description (.ppd) up to 2 MB.")
        }
        let blocked = ["*cupsfilter","*cupscommands","*cupsdriver","*cupsiccprofile","*cupsportmonitor","*include","*foomatic","*apdialogextension","*apprintericonpath","*cupsfinishingtemplate","*cupsprofiles"]
        for line in source.lowercased().components(separatedBy:.newlines) {
            let text = line.trimmingCharacters(in:.whitespaces)
            if blocked.contains(where:{text.hasPrefix($0)}) {
                throw Failure("This description refers to external software. Install the official driver and choose it under Installed instead.")
            }
        }
    }
    func withFile(_ action:(String)throws->Void) throws {
        try Self.validate(file)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:folder) }
        let path = folder.appendingPathComponent("printer.ppd")
        try file.write(to:path,options:.withoutOverwriting)
        if FileManager.default.isExecutableFile(atPath:"/usr/bin/cupstestppd") {
            do { try run("/usr/bin/cupstestppd",["-q",path.path]) }
            catch { throw Failure("macOS couldn’t validate this PPD. Choose another file.") }
        }
        try action(path.path)
    }
}

final class CustomLibrary:ObservableObject {
    static let shared = CustomLibrary()
    @Published private(set) var items:[LocalPPD] = []
    @Published var errorText = ""
    private let location = URL.applicationSupportDirectory.appendingPathComponent("SimplePrint/CustomDrivers")
    private init() {
        let files = (try? FileManager.default.contentsOfDirectory(at:location,includingPropertiesForKeys:nil)) ?? []
        items = files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf:url), let item = try? JSONDecoder().decode(LocalPPD.self,from:data),
                  item.id.uuidString == url.deletingPathExtension().lastPathComponent else { return nil }
            return item
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func save(_ item:LocalPPD) throws {
        guard !item.name.isEmpty, item.name.count <= 80, !items.contains(where:{$0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame}) else { throw Failure("Choose a unique name of up to 80 characters.") }
        try item.withFile { _ in }
        try FileManager.default.createDirectory(at:location,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(item).write(to:location.appendingPathComponent(item.id.uuidString+".json"),options:.atomic)
        items.append(item)
        errorText = ""
    }
    func remove(_ item:LocalPPD) {
        do {
            try FileManager.default.removeItem(at:location.appendingPathComponent(item.id.uuidString+".json"))
            items.removeAll { $0.id == item.id }
            errorText = ""
        } catch { errorText = error.localizedDescription }
    }
}

struct CustomDrivers:View {
    @ObservedObject var library = CustomLibrary.shared
    @State private var adding = false
    @State private var removing:LocalPPD?
    var body:some View {
        Section("Custom drivers") {
            ForEach(library.items) { item in
                HStack {
                    VStack(alignment:.leading) {
                        Text(item.name)
                        if !item.detail.isEmpty { Text(item.detail).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button("Remove",systemImage:"trash") { removing = item }.labelStyle(.iconOnly).help("Remove from library")
                }
            }
            Button("Import Custom Driver…",systemImage:"plus") { adding = true }
            if !library.errorText.isEmpty { Text(library.errorText).foregroundStyle(.red) }
        }.sheet(isPresented:$adding) { ImportDriver() }
        .alert("Remove from the library?",isPresented:Binding(get:{ removing != nil },set:{if !$0 { removing = nil }})) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) { if let item = removing { library.remove(item) } }
        } message: { Text("Printers already using this file will keep working.") }
    }
}

struct ImportDriver:View {
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var make = ""
    @State private var model = ""
    @State private var filename = ""
    @State private var data = Data()
    @State private var issue = ""
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"ppd") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let handle = try FileHandle(forReadingFrom:url)
            defer { try? handle.close() }
            let bytes = try handle.read(upToCount:2_000_001) ?? Data()
            try LocalPPD.validate(bytes)
            data = bytes
            filename = url.lastPathComponent
            name = url.deletingPathExtension().lastPathComponent
            let lines = String(data:bytes,encoding:.isoLatin1)?.components(separatedBy:.newlines) ?? []
            func read(_ key:String) -> String {
                String((lines.first { $0.hasPrefix("*"+key+":") } ?? "").dropFirst(key.count+2)).trimmingCharacters(in:CharacterSet(charactersIn:" \""))
            }
            make = read("Manufacturer")
            model = read("ModelName")
            issue = ""
        } catch { data = Data(); filename = ""; issue = error.localizedDescription }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Import Custom Driver").font(.title2.weight(.semibold))
            Text("Choose a trusted .ppd printer description. You can select it later in Add Printer.").foregroundStyle(.secondary)
            HStack { Button("Choose File…",action:choose); Text(filename).lineLimit(1) }
            Form {
                TextField("Name",text:$name)
                TextField("Manufacturer",text:$make)
                TextField("Model",text:$model)
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") {
                    do {
                        try CustomLibrary.shared.save(LocalPPD(id:UUID(),name:name.trimmingCharacters(in:.whitespacesAndNewlines),make:make,model:model,file:data))
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(data.isEmpty || name.isEmpty)
            }
        }.padding(24).frame(width:420)
    }
}

struct ModelChooser:View {
    @Binding var chosen:String
    let rows:[String]
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Installed drivers").font(.headline)
            TextField("Search by manufacturer or model",text:$query).textFieldStyle(.roundedBorder)
            List(rows.filter { query.isEmpty || DriverRecord.key($0).contains(DriverRecord.key(query)) },id:\.self) { line in
                Button {
                    chosen = line
                    dismiss()
                } label: {
                    VStack(alignment:.leading,spacing:3) {
                        Text(String(line.split(separator:" ",maxSplits:1).last ?? ""))
                        Text(String(line.split(separator:" ").first ?? "")).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(18).frame(width:460,height:440)
    }
}
