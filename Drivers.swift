import SwiftUI

struct DriverRecord: Codable, Identifiable {
    let brand:String
    let model:String
    var id:String { brand+" "+model }
    static let catalog:[DriverRecord] = {
        guard let url = Bundle.main.url(forResource:"Drivers",withExtension:"json"),
              let data = try? Data(contentsOf:url) else { return [] }
        return (try? JSONDecoder().decode([DriverRecord].self,from:data)) ?? []
    }()
    static func key(_ text:String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    static func match(_ text:String) -> DriverRecord? {
        let normalized = text.lowercased().replacingOccurrences(of:"hewlett-packard",with:"hp").replacingOccurrences(of:"hewlett packard",with:"hp")
        let words = normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let matches = catalog.filter { record in
            guard words.contains(record.brand.lowercased()) else { return false }
            let token = key(record.model)
            for i in words.indices {
                if words[i...].prefix(8).indices.contains(where:{ words[i...$0].joined() == token }) { return true }
            }
            return false
        }
        return matches.count == 1 ? matches.first : nil
    }
    static func index(_ listing:String) -> [String:[String]] {
        var result = [String:[String]]()
        for line in listing.components(separatedBy:"\n") {
            let pair = line.split(separator:" ",maxSplits:1)
            guard pair.count == 2, let record = match(String(pair[1])) else { continue }
            if !(result[record.id] ?? []).contains(line) { result[record.id,default:[]].append(line) }
        }
        return result
    }
    func installed(_ listing:String) -> [String] {
        Self.index(listing)[id] ?? []
    }
    func offers(_ listing:String) -> [String] {
        listing.components(separatedBy:"\n").compactMap { line in
            let row = line.trimmingCharacters(in:.whitespaces)
            guard row.hasPrefix("* Label: ") else { return nil }
            let label = String(row.dropFirst(9))
            let lower = label.lowercased()
            guard lower.hasPrefix(brand.lowercased()+" "), lower.contains("printer driver"),
                  !["firmware","scanner","security","macos"].contains(where:lower.contains),
                  label.range(of:"^[A-Za-z0-9 ._()+-]+$",options:.regularExpression) != nil,
                  lower.range(of:"^"+brand.lowercased()+" printer drivers?([ -]+v?[0-9.]+)?$",options:.regularExpression) != nil || Self.match(label)?.id == id else { return nil }
            return label
        }
    }
}

final class DriverStore:ObservableObject {
    @Published var selected:DriverRecord?
    @Published var local = [String:[String]]()
    @Published var localIssue = ""
    func inspect() async {
        let result = await Task.detached(priority:.utility) {
            (try? run("/usr/sbin/lpinfo",["-m"])).map(DriverRecord.index)
        }.value
        guard !Task.isCancelled else { return }
        await MainActor.run {
            self.local = result ?? [:]
            self.localIssue = result == nil ? "Couldn’t read installed drivers." : ""
        }
    }
    @Published var available = ""
    @Published var status = ""
    @Published var busy = false
    func check(_ record:DriverRecord, install:String? = nil) {
        guard !busy else { return }
        app.setupTasks += 1
        busy = true
        available = ""
        status = install == nil ? "Checking Software Update…" : "Downloading and installing…"
        DispatchQueue.global(qos:.utility).async {
            defer { DispatchQueue.main.async { app.setupTasks -= 1 } }
            do {
                let tool = "/usr/sbin/softwareupdate"
                let offered = try run(tool,["--list"])
                let matches = record.offers(offered)
                if let label = install {
                    guard matches.contains(label) else { throw Failure("This update is no longer available.") }
                    let script = "on run argv\n do shell script \"/usr/sbin/softwareupdate --install \" & quoted form of (item 1 of argv) with administrator privileges\nend run"
                    try run("/usr/bin/osascript",["-e",script,label])
                }
                let local = (try? run("/usr/sbin/lpinfo",["-m"])).map(DriverRecord.index)
                DispatchQueue.main.async {
                    self.local = local ?? [:]
                    self.localIssue = local == nil ? "Couldn’t verify installed drivers." : ""
                    self.available = install == nil ? offered : ""
                    self.status = install != nil ? ((local?[record.id] ?? []).isEmpty ? "Software Update finished. No matching driver was found on this Mac." : "Matching driver found. Return to Add Printer to finish setup.") :
                        matches.isEmpty ? "Software Update offers no matching printer driver." : "Select a package to install."
                    self.busy = false
                }
            } catch {
                DispatchQueue.main.async { self.busy = false; self.status = error.localizedDescription }
            }
        }
    }
}

struct LibraryPane:View {
    let printers:[Printer]
    @ObservedObject var store:DriverStore
    @State private var brand = "All"
    @State private var query = ""
    var choice:DriverRecord? { store.selected }
    let addPrinter:()->Void
    @State private var pending:String?
    var body:some View {
        Section {
            if choice == nil {
                TextField("Search manufacturer or model",text:$query)
                Picker("Brand",selection:$brand) {
                    ForEach(["All","Brother","Canon","Epson","HP"],id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            if let choice {
                HStack {
                    Text(choice.id).font(.headline)
                    Spacer()
                    Button("Change") { store.selected = nil; store.status = ""; store.available = "" }.disabled(store.busy)
                }
                Button("Check for Driver") { store.check(choice) }.disabled(store.busy)
                VendorInstaller(record:choice,store:store).id(choice.id)
                if store.busy { ProgressView().controlSize(.small) }
                if !store.status.isEmpty { Text(store.status).foregroundStyle(.secondary).textSelection(.enabled) }
                ForEach(choice.offers(store.available),id:\.self) { label in
                    HStack { Text(label); Spacer(); Button("Install…") { pending = label } }
                }
                if !store.localIssue.isEmpty { Text(store.localIssue) }
                if !(store.local[choice.id] ?? []).isEmpty {
                    Button("Continue to Add Printer",action:addPrinter).disabled(store.busy)
                }
                ForEach(store.local[choice.id] ?? [],id:\.self) { line in
                    Label(String(line.split(separator:" ",maxSplits:1).last ?? ""),systemImage:"checkmark.circle").help("Installed on this Mac")
                }
            } else {
                let connected = Set(printers.compactMap { DriverRecord.match($0.options["printer-make-and-model"] ?? $0.name)?.id })
                let results = DriverRecord.catalog.sorted { connected.contains($0.id) && !connected.contains($1.id) }.filter { (brand == "All" || $0.brand == brand) && (query.isEmpty || DriverRecord.key($0.id).contains(DriverRecord.key(query))) }
                if results.isEmpty { Text("No matches in the local catalog.") }
                ForEach(results) { record in
                    Button {
                        store.selected = record
                        store.status = ""
                        store.available = ""
                    } label: {
                        HStack {
                            Text(record.id)
                            Spacer()
                            if connected.contains(record.id) {
                                Text("Printer added").foregroundStyle(.secondary)
                            }
                            else if store.local[record.id] != nil { Text("Driver installed").foregroundStyle(.secondary) }
                            Image(systemName:"chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(store.busy)
                }
            }
        } header: { Text("Official printer drivers") } footer: {
            Text("Only the package you confirm downloads. Apple may offer one package for several models. AirPrint normally needs no download.")
        }
        .task { if !store.busy { await store.inspect() } }
        .alert("Download and install?",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending = nil}})) {
            Button("Cancel",role:.cancel) {}
            Button("Install") { if let choice, let pending { store.check(choice,install:pending) } }
        } message: { Text((pending ?? "") + "\nThis Apple package may cover several printers. Check the package name before installing.") }
    }
}
