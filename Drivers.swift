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
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let matches = catalog.filter { record in
            guard words.contains(record.brand.lowercased()) else { return false }
            let token = key(record.model)
            for i in words.indices {
                if words[i...].prefix(4).indices.contains(where:{ words[i...$0].joined() == token }) { return true }
            }
            return false
        }
        return matches.count == 1 ? matches.first : nil
    }
    func installed(_ listing:String) -> [String] {
        listing.components(separatedBy:"\n").filter { line in
            let pair = line.split(separator:" ",maxSplits:1)
            return pair.count == 2 && Self.match(String(pair[1]))?.id == id
        }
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
                  lower.hasPrefix(brand.lowercased()+" printer driver") || Self.match(label)?.id == id else { return nil }
            return label
        }
    }
}

final class DriverStore:ObservableObject {
    @Published var listing = ""
    @Published var available = ""
    @Published var status = ""
    @Published var busy = false
    func check(_ record:DriverRecord, install:String? = nil) {
        guard !busy else { return }
        busy = true
        available = ""
        status = install == nil ? "Checking Software Update…" : "Downloading and installing…"
        DispatchQueue.global(qos:.utility).async {
            do {
                let tool = "/usr/sbin/softwareupdate"
                let offered = try run(tool,["--list"])
                let matches = record.offers(offered)
                if let label = install {
                    guard matches.contains(label) else { throw Failure("This update is no longer available.") }
                    let script = "on run argv\n do shell script \"/usr/sbin/softwareupdate --install \" & quoted form of (item 1 of argv) with administrator privileges\nend run"
                    try run("/usr/bin/osascript",["-e",script,label])
                }
                let local = try run("/usr/sbin/lpinfo",["-m"])
                DispatchQueue.main.async {
                    self.listing = local
                    self.available = install == nil ? offered : ""
                    self.status = install != nil ? "Software Update finished. Check the installed matches below." :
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
    @State private var query = ""
    @State private var choice:DriverRecord?
    @State private var pending:String?
    var body:some View {
        Section {
            if choice == nil { TextField("Search manufacturer or model",text:$query) }
            if let choice {
                HStack {
                    Text(choice.id).font(.headline)
                    Spacer()
                    Button("Change") { self.choice = nil; store.status = ""; store.available = "" }.disabled(store.busy)
                }
                Button("Check for Driver") { store.check(choice) }.disabled(store.busy)
                if store.busy { ProgressView().controlSize(.small) }
                if !store.status.isEmpty { Text(store.status).foregroundStyle(.secondary).textSelection(.enabled) }
                ForEach(choice.offers(store.available),id:\.self) { label in
                    HStack { Text(label); Spacer(); Button("Install…") { pending = label } }
                }
                ForEach(choice.installed(store.listing),id:\.self) { line in
                    Label(String(line.split(separator:" ",maxSplits:1).last ?? ""),systemImage:"checkmark.circle").help("Installed on this Mac")
                }
            } else {
                let results = DriverRecord.catalog.filter { query.isEmpty || DriverRecord.key($0.id).contains(DriverRecord.key(query)) }
                if results.isEmpty { Text("No matches in the local catalog.") }
                ForEach(results) { record in
                    Button {
                        choice = record
                        store.status = ""
                        store.available = ""
                    } label: {
                        HStack {
                            Text(record.id)
                            Spacer()
                            if printers.contains(where:{DriverRecord.match($0.options["printer-make-and-model"] ?? $0.name)?.id == record.id}) {
                                Text("On this Mac").foregroundStyle(.secondary)
                            }
                            Image(systemName:"chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(store.busy)
                }
            }
        } header: { Text("Official printer drivers") } footer: {
            Text("Only the package you confirm downloads. Apple may offer one package for several models. AirPrint normally needs no download.")
        }
        .alert("Download and install?",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending = nil}})) {
            Button("Cancel",role:.cancel) {}
            Button("Install") { if let choice, let pending { store.check(choice,install:pending) } }
        } message: { Text(pending ?? "") }
    }
}
