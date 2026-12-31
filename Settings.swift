import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Network
import ServiceManagement

enum Pane:String,CaseIterable {
    case general = "General", presets = "Presets", printers = "My Printers", add = "Add Printer", drivers = "Drivers", diagnostics = "Diagnostics", updates = "Updates", about = "About"
    var symbol:String {
        switch self {
        case .presets: return "slider.horizontal.3"
        case .general: return "gearshape"
        case .printers: return "printer"
        case .add: return "plus.circle"
        case .drivers: return "externaldrive"
        case .diagnostics: return "stethoscope"
        case .updates: return "arrow.down.circle"
        case .about: return "info.circle"
        }
    }
}

struct SettingsPane:View {
    @ObservedObject private var updates = UpdateCenter.shared
    @StateObject private var driverStore = DriverStore()
    @State private var queue = VirtualQueue.read()
    private var pending:Bool { queue == .legacy || ppdPending }
    @State private var ppdPending = definitionChanged()
    @AppStorage("printer") var name = ""
    @AppStorage("mono") var mono = false
    @AppStorage("paper") var paper = "Letter"
    @AppStorage("duplex") var duplex = false
    @AppStorage("remember") var remember = false
    private var active:Bool { queue != .unmanaged }
    @AppStorage("instantPreview") private var instantPreview = true
    @ObservedObject private var stats = PreviewStats.shared
    @State var login = SMAppService.mainApp.status == .enabled
    @State var note = ""
    @State var pane:Pane? = .general
    @State var removing = false
    @State private var columns = NavigationSplitViewVisibility.all
    @State var list:[Printer] = []
    @State var loading = true
    @State private var connection:Printer?
    @State private var openQueue:Printer?
    @State var count:[String:Int] = [:]
    @State var refreshed:Date?
    @State private var picking = false
    @State private var renameIDs = [String]()
    @State private var alias = ""
    private var trimmedAlias:String { alias.trimmingCharacters(in:.whitespacesAndNewlines) }
    @State private var receiver = "Checking…"
    @State var refreshID = UUID()
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.3.0"
    let repo = "https://github.com/Tekwiz17/SimplePrint"
    var current:Pane { pane ?? .general }
    var body:some View {
        NavigationSplitView(columnVisibility:$columns) {
            List(selection:$pane) {
                Section {
                    ForEach([Pane.general,.presets],id:\.self) { item in
                        Label(item.rawValue,systemImage:item.symbol).tag(item)
                    }
                }
                Section("Printers") {
                    ForEach([Pane.printers,.add,.drivers,.diagnostics],id:\.self) { item in
                        Label(item.rawValue,systemImage:item.symbol).tag(item)
                    }
                }
                Section("App") {
                    ForEach([Pane.updates,.about],id:\.self) { item in
                        Label(item.rawValue,systemImage:item.symbol).badge(item == .updates && updates.release != nil ? 1 : 0).tag(item)
                    }
                }
            }.toolbar(removing:.sidebarToggle).listStyle(.sidebar).controlSize(.large)
            .safeAreaInset(edge:.bottom) {
                VStack(spacing:10) {
                    Button { ScanHelper.refresh(open:true) } label: {
                        Label("Open SimpleScan",systemImage:"scanner")
                            .frame(maxWidth:.infinity,minHeight:26)
                    }.help("Open SimpleScan (⇧⌘S)").keyboardShortcut("s",modifiers:[.command,.shift])
                    HStack {
                    Text("v"+version).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }.help("Quit SimplePrint")
                    }
                }.padding(16)
            }.navigationSplitViewColumnWidth(min:175,ideal:205,max:250)
        } detail: {
            VStack(alignment:.leading,spacing:0) {
                HStack {
                    Button { columns = columns == .detailOnly ? .all : .detailOnly } label: {
                        Image(systemName:"sidebar.left").frame(width:26,height:26)
                    }.buttonStyle(.borderless).help("Toggle sidebar").accessibilityLabel("Toggle sidebar")
                    if current == .drivers && (driverStore.selected != nil || driverStore.browsing) {
                        Button(action:driverStore.back) { Image(systemName:"chevron.left").frame(width:24,height:24) }
                            .buttonStyle(.borderless).disabled(driverStore.busy).help("Back").accessibilityLabel("Back")
                    }
                    Text(current.rawValue).font(.title2.weight(.semibold))
                    Spacer()
                    if [.printers,.diagnostics,.add].contains(current) {
                        if let refreshed { Text(refreshed,style:.time).font(.caption).foregroundStyle(.secondary) }
                        Button { refreshID = UUID() } label: { Image(systemName:"arrow.clockwise") }
                            .buttonStyle(.borderless).help("Refresh printer status").accessibilityLabel("Refresh printer status")
                    }
                }.padding(.horizontal,22).padding(.top,16).padding(.bottom,4)
                if current != .updates, let release = updates.release {
                    HStack {
                        Image(systemName:"arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                        Text("SimplePrint and SimpleScan "+release.version+" available").font(.callout)
                        Spacer()
                        Button("Review") { pane = .updates }
                    }.padding(12).glassPanel(14).padding(.horizontal,20).padding(.top,8)
                }
                if active && pending && current != .general {
                    Button("Virtual printer update pending · Open General") { pane = .general }.buttonStyle(.link).padding(.horizontal,22)
                }
                Form { content }.formStyle(.grouped).id(current)
                if !note.isEmpty {
                    HStack { Text(note).textSelection(.enabled); Spacer(); Button("Dismiss") { note = "" } }.padding()
                }
            }
        }.frame(minWidth:730,minHeight:510)
        .task(id:refreshID) {
            while !Task.isCancelled {
                let snapshot = await Task.detached(priority:.utility) { PrinterSnapshot() }.value
                if Task.isCancelled { return }
                let reserved = await Task.detached(priority:.utility) { snapshot.active && PrintSocket.loaded }.value
                guard !Task.isCancelled else { return }
                receiver = !snapshot.active ? "Not set up" : (reserved && app.listener != nil ? "Listening" : "Unavailable")
                list = snapshot.devices
                for device in list where device.connection == "Network" {
                    if let usb = device.routes(list).first(where:{$0.connection == "USB"}),
                       device.rememberedPeer([]) == nil { device.rememberPair(usb); usb.rememberPair(device) }
                }
                count = snapshot.jobs
                queue = snapshot.queue
                ppdPending = definitionChanged()
                loading = false
                refreshed = Date()
                try? await Task.sleep(nanoseconds:5_000_000_000)
            }
        }
        .sheet(isPresented:Binding(get:{ !renameIDs.isEmpty },set:{ if !$0 { renameIDs = [] } })) {
            VStack(alignment:.leading,spacing:14) {
                Text("Rename printer").font(.headline)
                TextField("Printer name",text:$alias)
                HStack {
                    Text("Leave blank to restore the macOS name.")
                    Spacer()
                    Text("\(trimmedAlias.count)/60").monospacedDigit()
                }.font(.caption)
                if trimmedAlias.count > 60 { Text("Use 60 characters or fewer.").font(.caption).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Cancel") { renameIDs = [] }.keyboardShortcut(.cancelAction)
                    Button("Save") {
                        let value = trimmedAlias
                        for id in renameIDs { UserDefaults.standard.set(value.isEmpty ? nil : value,forKey:"alias."+id) }
                        renameIDs = []
                        refreshID = UUID()
                    }.keyboardShortcut(.defaultAction).disabled(trimmedAlias.count > 60)
                }
            }.padding(24).frame(width:360)
        }
        .sheet(item:$connection) { p in ConnectionPanel(original:p,finished:{ refreshID = UUID() }) }
        .sheet(item:$openQueue) { printer in QueuePanel(queue:printer) }
        .alert("Remove the SimplePrint printer?",isPresented:$removing) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) { if active { configure() } }
        } message: { Text("Finish any pending SimplePrint jobs first. Your physical printers will stay installed.") }
    }

    @ViewBuilder var content:some View {
        switch current {
        case .general: general
        case .presets: PresetSettings(printers:list)
        case .printers: inventory
        case .drivers:
            LibraryPane(printers:list,store:driverStore)
            if driverStore.selected == nil && !driverStore.browsing { CustomDrivers() }
            
        case .add:
            Wizard(refreshID:refreshID,installedDevices:list,system:systemPrinters,findDriver:{ model in
                guard !driverStore.busy else { return }
                driverStore.query = ""
                driverStore.brand = "All"
                driverStore.selected = model
                driverStore.browsing = model == nil && !list.isEmpty
                driverStore.status = ""
                driverStore.available = ""
                pane = .drivers
            },finish:{
                refreshID = UUID()
                pane = .printers
            })
        case .diagnostics:
            Section("SimplePrint") {
                LabeledContent("Virtual printer",value:active ? "Installed" : "Missing")
                LabeledContent("PDF receiver",value:receiver)
                if active && receiver == "Unavailable" {
                    Button("Restart PDF Receiver") {
                        do { try app.startReceiver(); note = ""; refreshID = UUID() }
                        catch { note = error.localizedDescription }
                    }
                }
                if active {
                    LabeledContent("Print handoff",value:queue == .optimized ? "Optimized" : "Update available")
                    LabeledContent("Printer definition",value:ppdPending ? "Update available" : "Current")
                }
                Button("Manage in General") { pane = .general }
            }
            if let t = stats.last {
                Section("Last print preview") {
                    LabeledContent("Window opened",value:"\(t.panel) ms")
                    LabeledContent("PDF received",value:"\(t.transfer) ms")
                    LabeledContent("PDF checked",value:"\(t.parsed) ms")
                    LabeledContent("Preview ready",value:"\(t.preview) ms")
                    Text("Times start when the app receives the connection. They overlap and exclude earlier macOS processing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Print queues") {
                if list.isEmpty { inventoryRows }
                ForEach(list) { p in
                    HStack {
                        VStack(alignment:.leading,spacing:4) {
                            Text(p.name).fontWeight(.medium)
                            Text([p.connection,p.status,p.queueState].filter{!$0.isEmpty}.joined(separator:" · ")).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Check Connection") { connection = p }
                    }
                }
            }
            Button("Open Printers & Scanners",action:systemPrinters)
        case .updates: UpdatesPane()
        case .about:
            Section {
                HStack(spacing:16) {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:76,height:76)
                    VStack(alignment:.leading) {
                        Text("SimplePrint").font(.title2.bold())
                        Text("Version "+version+" · AGPLv3").foregroundStyle(.secondary)
                    }
                }
                Link("GNU Affero General Public License v3",destination:URL(string:repo+"/blob/main/LICENSE")!)
                Link("Source code",destination:URL(string:repo)!)
                Link("Report an issue",destination:URL(string:repo+"/issues")!)
            }
        }
    }

    @ViewBuilder var general:some View {
        Section {
            HStack(spacing:12) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:40,height:40)
                VStack(alignment:.leading,spacing:4) {
                    Text("Virtual printer").font(.headline)
                    Label(active ? "Installed" : "Not installed",systemImage:active ? "checkmark.circle.fill" : "minus.circle")
                        .foregroundStyle(active ? Color.green : Color.secondary)
                }
                Spacer()
                if !active { Button("Set Up SimplePrint",action:configure).buttonStyle(.borderedProminent) }
            }
            if active {
                DisclosureGroup(pending ? "Manage · Update available" : "Manage") {
                    if pending {
                        Button("Update virtual printer") {
                            do { try updateQueue(allowPrompt:true); queue = VirtualQueue.read(); ppdPending = definitionChanged(); note = "" }
                            catch { note = error.localizedDescription }
                        }
                    }
                    Button("Remove SimplePrint Printer",role:.destructive) { removing = true }
                }
            }
        
            Toggle("Instant Preview",isOn:$instantPreview).toggleStyle(.switch)
                .onChange(of:instantPreview) { _,on in
                    if on { app.warmPreview() } else { app.discardStandby() }
                }
            Text("Keep an empty window ready for one minute after launch or printing. No document is kept in the spare window.")
                .font(.caption).foregroundStyle(.secondary)
            Text("The print receiver starts on demand. Open at login also starts the app for background update checks.").font(.caption).foregroundStyle(.secondary)
            Toggle("Open at login",isOn:Binding(get:{login},set:{ enabled in
                do {
                    if enabled { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                    if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                } catch { note = error.localizedDescription }
                login = SMAppService.mainApp.status == .enabled
            })).toggleStyle(.switch)
            }
            Section("Print defaults") {
                LabeledContent("Preferred printer") {
                    Button {
                        picking = true
                    } label: {
                        HStack {
                            Text(list.first(where:{$0.id == name})?.name ?? (name.isEmpty ? "None" : name)).lineLimit(1)
                            Image(systemName:"chevron.down")
                        }
                    }.popover(isPresented:$picking) {
                        VStack(alignment:.leading) {
                            Text("Preferred printer").font(.headline)
                            PrinterChoices(devices:list,selected:name,defaults:true) { device in
                                name = device.id
                                if let key = device.routeKey(list) { UserDefaults.standard.set(name,forKey:"defaultRoute."+key) }
                                picking = false
                            }
                            Button("None") { name = ""; picking = false }
                        }.padding().frame(width:440)
                    }
                }
            Picker("Default color",selection:$mono) {
                Text("Black & white").tag(true)
                Text("Color").tag(false)
            }
            PaperPicker(paper:$paper)
            Toggle("Two-sided",isOn:$duplex).toggleStyle(.switch)
            }
            Section {
                Toggle("Remember settings per printer",isOn:$remember).toggleStyle(.switch)
            } footer: {
                Text("A printer’s assigned preset takes priority.").foregroundStyle(.secondary)
                Button("Manage Presets") { pane = .presets }.buttonStyle(.link)
        }
    }

    @ViewBuilder var inventoryRows:some View {
        if loading { ProgressView() }
        else if list.isEmpty { Text("No physical printers found.").foregroundStyle(.secondary) }
        ForEach(list) { p in
            if let hint = p.guidance { Text(hint).font(.caption).foregroundStyle(.secondary) }
            LabeledContent(p.name,value:(p.status.isEmpty ? "Unknown" : p.status) + (count[p.id].map { " · \($0) queued" } ?? ""))
        }
    }
    @ViewBuilder var inventory:some View {
        if list.isEmpty {
            Section { inventoryRows; Button("Add a printer") { pane = .add } }
        }
        ForEach(list.filter { $0.connection != "USB" || $0.routes(list).count == 1 }) { p in
            Section {
                let group = p.routes(list)
                DisclosureGroup {
                    Button("Rename in SimplePrint…") {
                        alias = p.name
                        renameIDs = group.map(\.id)
                        if p.rememberedPeer(list) != nil,
                           let peer = UserDefaults.standard.dictionary(forKey:p.pairStorage)?["id"] as? String {
                            renameIDs.append(peer)
                        }
                    }
                    if group.count > 1 {
                        VStack(alignment:.leading,spacing:6) {
                            Text("Default connection")
                            RouteSwitch(devices:list,printer:p,selected:p.preferredRoute(list).id) { device in
                                guard let key = p.routeKey(list) else { return }
                                UserDefaults.standard.set(device.id,forKey:"defaultRoute."+key)
                                if group.contains(where:{$0.id == name}) { name = device.id }
                                refreshID = UUID()
                            }
                        }
                        ForEach(group) { device in
                            DisclosureGroup(device.route) { details(device) }
                        }
                        Button("Separate printers") { pair(p,false) }
                    } else { details(p) }
                } label: {
                    PrinterHeading(p:p)
                    if group.count > 1 { Text("+ USB").foregroundStyle(.secondary) }
                }
                if p.connection == "Network", group.count == 1, let usb = p.candidate(list),
                   UserDefaults.standard.object(forKey:p.pairKey(usb)) == nil {
                    HStack {
                        Text("Also connected as "+usb.name+" over USB? Merge only if this is the same printer. macOS settings stay unchanged.").font(.callout)
                        Spacer()
                        Button("Merge") { pair(p,true) }
                    }
                } else if p.connection == "Network", group.count == 1, p.candidate(list) != nil {
                    Button("Merge USB and network in SimplePrint") { pair(p,true) }
                }
            }
        }
        Button("Open Printers & Scanners",action:systemPrinters)
    }
    func pair(_ printer:Printer,_ enabled:Bool) {
        guard let other = printer.candidate(list) else { return }
        if enabled {
            printer.rememberPair(other); other.rememberPair(printer)
            let prefs = UserDefaults.standard
            if let label = prefs.string(forKey:"alias."+printer.id) ?? prefs.string(forKey:"alias."+other.id) {
                for id in [printer.id,other.id] { prefs.set(label,forKey:"alias."+id) }
            }
        }
        else {
            UserDefaults.standard.removeObject(forKey:printer.pairStorage)
            UserDefaults.standard.removeObject(forKey:other.pairStorage)
            UserDefaults.standard.removeObject(forKey:"defaultRoute."+printer.pairKey(other))
        }
        UserDefaults.standard.set(enabled,forKey:printer.pairKey(other))
        list = Array(list)
    }
    @ViewBuilder func details(_ p:Printer) -> some View {
                LabeledContent("Queue",value:p.id)
                LabeledContent("Model / driver",value:p.options["printer-make-and-model"] ?? "Unavailable")
                DisclosureGroup("Connection details") {
                    LabeledContent("Connection",value:p.connection.isEmpty ? "Unknown" : p.connection)
                    LabeledContent("macOS default",value:p.standard ? "Yes" : "No")
                }
                    if let model = p.driverRecord {
                        Button("Driver details") {
                            driverStore.browsing = false
                            driverStore.available = ""
                            driverStore.query = ""
                            driverStore.brand = "All"
                            driverStore.selected = model
                            driverStore.status = ""
                            pane = .drivers
                        }.disabled(driverStore.busy)
                    }
                    if let hint = p.guidance { Text(hint).foregroundStyle(.secondary) }
                    HStack {
                        Button("Manage Queue & Test Page…") { openQueue = p }
                        Spacer()
                        Button("Check Connection") { connection = p }
                    }
                    if let jobs = count[p.id] { LabeledContent("Queued jobs",value:String(jobs)) }
                        SupplyView(p:p)
    }
    func systemPrinters() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Print-Scan-Settings.extension")!)
    }
    func configure() {
        do {
            guard let path = Bundle.main.path(forResource:"SimplePrint",ofType:"ppd") else { throw Failure("Missing printer definition.") }
            if !active, (try? run("/usr/bin/lpstat",["-v","SimplePrint"])) != nil {
                throw Failure("Another printer already uses this name.")
            }
            guard active == installed() else { queue = VirtualQueue.read(); return }
            let args = active ? ["-x","SimplePrint"] : ["-p","SimplePrint","-E","-D","SimplePrint","-v",uri,"-P",path,"-o","printer-is-shared=false"]
            let removingQueue = active
            if !removingQueue {
                if app.listener == nil { app.listener = try JobChannel() }
                try PrintSocket.install()
            }
            do { try administer(args) }
            catch {
                if !removingQueue && !installed() { try? PrintSocket.remove(); app.listener = nil }
                throw error
            }
            UserDefaults.standard.set(active ? nil : definition(),forKey:"installedDefinition")
            queue = VirtualQueue.read()
            if removingQueue && !active {
                app.listener = nil
                try PrintSocket.remove()
            }
            ppdPending = definitionChanged()
            note = ""
        } catch { note = error.localizedDescription }
    }
}

