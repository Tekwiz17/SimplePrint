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
    private static let lookup = Dictionary(grouping:catalog,by:{ key($0.model) })
    static func identify(_ evidence:[String]) -> DriverRecord? {
        let records = evidence.compactMap { match($0) }
        return Set(records.map(\.id)).count == 1 ? records.first : nil
    }
    static func match(_ text:String) -> DriverRecord? {
        let normalized = text.lowercased().replacingOccurrences(of:"hewlett-packard",with:"hp").replacingOccurrences(of:"hewlett packard",with:"hp")
        let words = normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let brands = Set(words)
        var matches = [String:DriverRecord]()
        for start in words.indices {
            var token = ""
            for word in words[start...].prefix(8) {
                token += word
                guard let candidates = lookup[token] else { continue }
                for item in candidates where brands.contains(item.brand.lowercased()) {
                    matches[item.id] = item
                }
            }
        }
        return matches.count == 1 ? matches.values.first : nil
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

extension Printer {
    var driverRecord:DriverRecord? {
        let model = options["printer-make-and-model"] ?? ""
        let device = options["printer-device-id"] ?? ""
        let fields = device.split(separator:";").compactMap { part -> String? in
            let pair = part.split(separator:":",maxSplits:1)
            guard pair.count == 2, ["MFG","MANUFACTURER","MDL","MODEL"].contains(pair[0].uppercased()) else { return nil }
            return String(pair[1])
        }
        let hardware = [model,fields.joined(separator:" ")]
        if hardware.contains(where:{ DriverRecord.match($0) != nil }) { return DriverRecord.identify(hardware) }
        return DriverRecord.identify([name,id])
    }
    var driverAdvice:String {
        let model = (options["printer-make-and-model"] ?? "").lowercased()
        if model.contains("airprint") || model.contains("ipp everywhere") {
            return "Driverless printing is configured. Keep it if the features you need are available."
        }
        if connection == "USB" { return "Check the installed model driver before downloading another package." }
        return "If printing works, keep the current queue. An available package may be optional."
    }
}

final class DriverStore:ObservableObject {
    @Published var lastScan:Date?
    @Published var scanMessage = ""
    func scan(_ records:[DriverRecord]) {
        guard !busy, !records.isEmpty else { return }
        busy = true
        app.setupTasks += 1
        scanMessage = "Checking Software Update…"
        lastScan = nil
        available = ""
        DispatchQueue.global(qos:.utility).async {
            let result = Result { try run("/usr/sbin/softwareupdate",["--list"]) }
            let models = (try? run("/usr/sbin/lpinfo",["-m"])).map(DriverRecord.index)
            DispatchQueue.main.async {
                defer { self.busy = false; app.setupTasks -= 1 }
                self.local = models ?? [:]
                self.localIssue = models == nil ? "Couldn’t check local drivers." : ""
                switch result {
                case .success(let listing):
                    self.available = listing
                    self.lastScan = Date()
                    UserDefaults.standard.set(Date(),forKey:"lastDriverScan")
                    let packages = Set(records.flatMap { $0.offers(listing) })
                    self.scanMessage = packages.isEmpty ? "No matching packages offered by Software Update." :
                        "\(packages.count) \(packages.count == 1 ? "package" : "packages") available for review."
                case .failure(let failure):
                    self.scanMessage = String(failure.localizedDescription.prefix(240))
                }
            }
        }
    }
    @Published var selected:DriverRecord?
    @Published var browsing = false
    @Published var query = ""
    @Published var brand = "All"
    func back() {
        if selected != nil { selected = nil; status = "" }
        else { browsing = false; query = ""; brand = "All" }
    }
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
        scanMessage = ""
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
                    self.status = install != nil ? ((local?[record.id] ?? []).isEmpty ? "Software Update finished. No matching driver was found on this Mac." : "Matching driver installed.") :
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
    private var brand:String { store.brand }
    private var browse:Bool { store.browsing }
    private var query:String { store.query }
    @AppStorage("checkDriversOnOpen") private var autoCheck = false
    private var known:[DriverRecord] {
        let ids = Set(printers.compactMap { $0.driverRecord?.id })
        return DriverRecord.catalog.filter { ids.contains($0.id) }
    }
    private var scanKey:String { (autoCheck ? "on" : "off") + known.map(\.id).joined(separator:"|") }
    @ViewBuilder private var dashboard:some View {
        Section {
            HStack {
                Text("Your printers").font(.headline)
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
                Button("Check for Updates") { store.scan(known) }.disabled(store.busy || known.isEmpty)
            }
            ForEach(known) { record in
                Button {
                    store.selected = record
                    store.status = ""
                } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:3) {
                            Text(record.id)
                            if let printer = printers.first(where:{ $0.driverRecord?.id == record.id }) {
                                Text(printer.driverAdvice).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if !record.offers(store.available).isEmpty {
                            Text("Review").foregroundStyle(Color.accentColor)
                        } else if store.local[record.id] != nil {
                            Text("Installed").foregroundStyle(.secondary)
                        } else { Text("Details").foregroundStyle(.secondary) }
                        Image(systemName:"chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(store.busy)
            }
            let missing = printers.filter { $0.driverRecord == nil }
            if !missing.isEmpty {
                ForEach(missing) { p in
                    VStack(alignment:.leading,spacing:4) {
                        Text(p.name)
                        Text(p.driverAdvice).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if !store.scanMessage.isEmpty { Text(store.scanMessage).font(.callout) }
            if let date = store.lastScan { LabeledContent("Last checked",value:date.formatted()).font(.caption) }
            Toggle("Check daily when I open Drivers",isOn:$autoCheck).toggleStyle(.switch)
            } footer: {
                Text("AirPrint usually needs no driver. Downloads always ask for approval.")
        }
    }
    var choice:DriverRecord? { store.selected }

    @State private var pending:String?
    var body:some View {
        if choice == nil && !printers.isEmpty && !browse { dashboard }
        Section {
            if choice == nil && !printers.isEmpty && !browse {
                Button("Find Driver",systemImage:"magnifyingglass") { store.browsing = true }
            }
            if choice == nil && (browse || printers.isEmpty) {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search by manufacturer or model",text:$store.query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { store.query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }.padding(9).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                Picker("Brand",selection:$store.brand) {
                    ForEach(["All","Brother","Canon","Epson","HP"],id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            if let choice {
                HStack {
                    Text(choice.id).font(.headline)
                    Spacer()
                    
                }
                ForEach(printers.filter{$0.driverRecord?.id == choice.id}) { p in
                    VStack(alignment:.leading,spacing:4) {
                        Text(p.name+" · "+p.connection).fontWeight(.medium)
                        Text(p.driverAdvice).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Button("Check macOS Software Update") { store.check(choice) }.disabled(store.busy)
                VendorInstaller(record:choice,store:store).id(choice.id)
                if store.busy { ProgressView().controlSize(.small) }
                if !store.status.isEmpty { Text(store.status).foregroundStyle(.secondary).textSelection(.enabled) }
                ForEach(choice.offers(store.available),id:\.self) { label in
                    HStack {
                        VStack(alignment:.leading) {
                            Text(label)
                            Text(DriverRecord.match(label)?.id == choice.id ? "Model match" : "Manufacturer-wide package · verify model support")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Install…") { pending = label }.disabled(store.busy)
                    }
                }
                if !store.localIssue.isEmpty { Text(store.localIssue) }
                
                ForEach(store.local[choice.id] ?? [],id:\.self) { line in
                    Label(String(line.split(separator:" ",maxSplits:1).last ?? ""),systemImage:"checkmark.circle").help("Installed on this Mac")
                }
            } else if browse || printers.isEmpty {
                let connected = Set(known.map(\.id))
                let results = DriverRecord.catalog.sorted { connected.contains($0.id) && !connected.contains($1.id) }.filter { (brand == "All" || $0.brand == brand) && (query.isEmpty || DriverRecord.key($0.id).contains(DriverRecord.key(query))) }
                if results.isEmpty { Text("No matches in the local catalog.") }
                ForEach(results) { record in
                    Button {
                        store.selected = record
                        store.status = ""
                        store.scanMessage = ""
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
        } header: { Text(choice != nil ? "Driver options" : "Find a driver") } footer: {
            if choice != nil { Text("Confirm the model before installing. Some packages cover several printers.") }

        }
        .task(id:scanKey) {
            let last = UserDefaults.standard.object(forKey:"lastDriverScan") as? Date ?? .distantPast
            if autoCheck && !known.isEmpty && Date().timeIntervalSince(last) >= 86400 {
                store.scan(known)
            } else if !store.busy { await store.inspect() }
        }
        .alert("Download and install?",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending = nil}})) {
            Button("Cancel",role:.cancel) {}
            Button("Install") { if let choice, let pending { store.check(choice,install:pending) } }
        } message: { Text((pending ?? "") + "\nThis Apple package may cover several printers. Check the package name before installing.") }
    }
}
