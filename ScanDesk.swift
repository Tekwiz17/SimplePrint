import SwiftUI
import ImageCaptureCore

struct ScanDesk:View {
    @ObservedObject var model:Studio
    @ObservedObject var direct:DirectScanner
    @ObservedObject var catalog:ScannerList
    @AppStorage("scanAutoConnect") private var automatic = true
    @AppStorage("lastScannerChoice") private var saved = ""
    @State private var paused = false
    @State private var target:Printer?
    @State private var manual = false
    @State private var started = false
    @Environment(\.colorScheme) private var scheme
    private var testing:Bool { CommandLine.arguments.contains("--window-test") }
    private var connected:Bool { direct.connected || model.device != nil }
    private struct ProbeKey:Hashable { let sources:[ScanSource]; let revision:Int; let connected:Bool; let retrySaved:Bool }
    private var checking:Bool { model.looking || direct.searching || catalog.probing }
    private var choices:[ScannerChoice] { catalog.choices(model,direct) }
    private var sources:[ScanSource] {
        ScanSource.sources(model.queues,model.resolved,saved:UserDefaults.standard.string(forKey:"scanAddress") ?? "",method:UserDefaults.standard.string(forKey:"scanMethod") ?? "Auto")
    }
    private var autoID:String {
        choices.map(\.id).joined(separator:"|")+String(automatic)+String(checking)+String(paused)+String(manual)+String(connected)+String(direct.busy)
    }
    private func choose(_ item:ScannerChoice) {
        if case .native = item.route { for p in model.queues where item.matchesQueue(p) { p.markSetup(item.id) } }
        paused = true
        direct.message = ""
        switch item.route {
        case .native(let device):
            model.device = device
            saved = item.id
        case .direct(let p): direct.select(p,name:item.title)
        case .vendor(let v): direct.pick(v,name:item.title)
        }
    }
    private func change() {
        paused = true
        model.device = nil
        direct.disconnect()
        catalog.refresh()
        model.refreshQueues()
        direct.discover()
    }
    private func retry() {
        paused = false
        direct.message = ""
        catalog.refresh()
        model.retry()
        direct.discover()
    }
    private var backdrop:some View {
        ZStack {
            Color(nsColor:.windowBackgroundColor)
            RadialGradient(colors:[Color.teal.opacity(scheme == .dark ? 0.20 : 0.13),.clear],center:UnitPoint(x:0.28,y:0.44),startRadius:8,endRadius:480)
        }
    }
    var body:some View {
        Group {
            if let device = model.device {
                VStack(spacing:0) {
                    HStack {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Connected")
                        Text(model.label(device)).font(.headline).lineLimit(2).help(model.label(device))
                        Spacer()
                        Button("Change scanner",action:change)
                    }.padding(12).glassPanel(16).padding(14)
                    Capture(studio:model,device:device)
                }
            } else {
                HStack(spacing:24) {
                    VStack(spacing:6) {
                        Platen(active:true,color:!connected || ["RGB24","Default"].contains(direct.color))
                            .frame(maxWidth:360,maxHeight:334)
                        if direct.connected {
                            Text(direct.busy ? "Scanning…" : (direct.profile?.feeder == true ? "Load the document feeder" : direct.vendor != nil ? "Place your document in the scanner" : "Place your document face down"))
                                .font(.title3.weight(.medium)).multilineTextAlignment(.center)
                            Text("Review each page before adding it.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth:.infinity)
                    ScrollView {
                        VStack(alignment:.leading,spacing:16) {
                            if direct.connected { controls } else { setup }
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(22)
                    }.scrollBounceBehavior(.basedOnSize).frame(width:392,alignment:.leading).glassPanel(26)
                .accessibilityElement(children:.contain)
                }.padding(.horizontal,32).padding(.vertical,20)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(backdrop)
        .sheet(isPresented:$manual) {
            ManualScanner(direct:direct,printer:target,model:model,choose:choose)
        }
        .onAppear {
            guard !started, !testing, !connected else { return }
            started = true
            if !direct.searching { direct.discover() }
        }
        .task(id:ProbeKey(sources:sources,revision:catalog.revision,connected:connected,retrySaved:automatic && !paused && !manual)) {
            guard !testing, !connected else { return }
            let candidates = sources
            await catalog.probe(candidates)
            // Retry only the last scanner as it wakes. Never retry a capture.
            guard automatic, !paused, !manual, !saved.isEmpty,
                  let last = candidates.first(where:{ $0.address == saved }) else { return }
            for delay in [2,5,10] {
                guard !Task.isCancelled, catalog.verified[last] == nil else { return }
                do { try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000_000) } catch { return }
                guard !Task.isCancelled, !connected, !direct.busy else { return }
                await catalog.probe(candidates.filter { $0 == last || catalog.verified[$0] != nil })
            }
        }
        .task(id:autoID) {
            guard !testing,automatic,!connected,!paused,!manual,!direct.busy else { return }
            let ids = choices.map(\.id)
            guard let preferred = ScannerChoice.automatic(ids,saved:saved,enabled:automatic) else { return }
            if preferred != saved {
                try? await Task.sleep(nanoseconds:checking ? 1_500_000_000 : 350_000_000)
            }
            guard !Task.isCancelled, !connected, !direct.busy, let match = choices.first(where:{$0.id == preferred}) else { return }
            choose(match)
        }
        .onChange(of:model.device == nil) { _,gone in if gone { paused = true } }
        .onChange(of:direct.connected) { _,ready in
            if ready, let choice = choices.first(where:{$0.id == saved}) {
                for p in model.queues where choice.matchesQueue(p) { p.markSetup(choice.id) }
            }
        }
        .onChange(of:automatic) { _,on in if on { paused = false } }
    }

    private var connectedName:String {
        guard let id = direct.vendor?.id ?? direct.profile?.link.id else { return direct.displayName }
        let known = model.queues.filter { UserDefaults.standard.string(forKey:$0.setupKey) == id }
        return known.count == 1 ? known[0].name : direct.displayName
    }
    private func setupPrinter(_ printer:Printer) {
        paused = true
        target = printer
        let host = URL(string:printer.address)?.host ?? ""
        direct.address = ScanLink.local(host) ? host : ""
        direct.method = "Auto"
        manual = true
    }
    private func pairRow(_ pair:[Printer]) -> some View {
        HStack {
            PrinterArt(printer:pair.first)
            VStack(alignment:.leading) {
                Text(pair[0].name).fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
                HStack {
                    ForEach(pair) { p in
                        let choice = choices.first { $0.matchesQueue(p) }
                        Button(p.connection) {
                            if let choice { choose(choice) } else { setupPrinter(p) }
                        }.help(choice == nil ? "Set up "+p.connection : "Connect via "+p.connection)
                    }
                }
            }
            Spacer()
        }.padding(10).background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder private var setup:some View {
        let pairs = ScannerChoice.pairs(model.queues)
        let paired = pairs.flatMap { $0 }
        let options = choices.filter { option in !paired.contains(where:option.matchesQueue) }
        let remaining = model.queues.filter { p in
            !paired.contains(where:{$0.id == p.id}) && !choices.contains(where:{$0.matchesQueue(p)}) && !p.wasSetUp
        }
        Text(direct.busy ? "Connecting…" : !options.isEmpty || !pairs.isEmpty || !remaining.isEmpty ? "Choose a scanner" : checking ? "Finding scanners…" : "No scanners found")
            .font(.system(size:23,weight:.semibold,design:.rounded))
        if direct.busy {
            HStack { ProgressView().controlSize(.small); Text(direct.message).fixedSize(horizontal:false,vertical:true); Spacer(); Button("Cancel") { direct.cancel() } }
        } else {
            if options.isEmpty && pairs.isEmpty && remaining.isEmpty {
                if model.networkBlocked {
                    Text("Allow SimpleScan to find devices on your local network.").foregroundStyle(.secondary)
                    Button("Open Local Network Settings…") { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!) }
                } else {
                    Text(checking ? "Checking SimplePrint, nearby scanners and USB." : "Wake your scanner and check that it’s on the same network as your Mac, or connect by USB.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            } else {
                ScrollView {
                    VStack(spacing:4) {
                        ForEach(pairs.indices,id:\.self) { index in pairRow(pairs[index]) }
                        ForEach(options) { item in
                            Button { choose(item) } label: {
                                HStack(spacing:12) {
                                    PrinterArt(printer:model.queues.first { $0.name == item.title })
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(item.title).fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
                                        Text(item.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                    }
                                    Spacer()
                                    Image(systemName:item.id == saved ? "checkmark" : "chevron.right").foregroundStyle(item.id == saved ? Color.accentColor : Color.secondary)
                                }.padding(10).background(item.id == saved ? Color.accentColor.opacity(0.11) : Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Connect to "+item.title).accessibilityValue(item.id == saved ? "Last used" : "")
                        }
                        if !remaining.isEmpty {
                            Text("Set up from SimplePrint").font(.subheadline.weight(.medium)).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,5)
                            ForEach(remaining) { printer in
                                Button {
                                    setupPrinter(printer)
                                } label: {
                                    HStack(spacing:10) {
                                        PrinterArt(printer:printer)
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(printer.name).fixedSize(horizontal:false,vertical:true)
                                            Text(printer.connection+" · Check scan support").font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                    }.padding(.horizontal,10).frame(minHeight:60).background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                                }.buttonStyle(.plain).help("Set up scanning for "+printer.name)
                            }
                        }
                    }
                }.frame(height:min(255,CGFloat(options.count+remaining.count+pairs.count)*74+48))
            }
            if model.networkBlocked && (!options.isEmpty || !pairs.isEmpty || !remaining.isEmpty) { Text("Allow Local Network access in System Settings.").font(.callout) }
            if !direct.message.isEmpty { Text(direct.message).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true) }
            Toggle("Auto-connect",isOn:$automatic).toggleStyle(.switch).frame(maxWidth:.infinity,alignment:.leading)
                .help("Reconnect to your last scanner. On first use, select the only scanner found.")
            Divider()
            HStack {
                Button("Other Scanner…") { paused = true; target = nil; direct.method = "Auto"; manual = true }.buttonStyle(.link)
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button(action:retry) { Image(systemName:"arrow.clockwise").frame(width:24,height:24) }
                    .disabled(model.looking || direct.searching).help("Search again").accessibilityLabel("Search again")
            }
        }
    }
    @ViewBuilder private var controls:some View {
        let resolutions = direct.profile?.resolutions ?? direct.vendorDPI
        let modes = direct.profile?.colors ?? direct.vendorModes
        let family = direct.profile?.link.kind ?? direct.vendor?.family ?? "Network"
        HStack {
            if !direct.busy && !direct.message.isEmpty {
                Label("Check scanner",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                if direct.busy { ProgressView().controlSize(.small); Text("Scanning…") }
                else { Label("Connected",systemImage:"checkmark.circle.fill").foregroundStyle(.green).fontWeight(.medium) }
            }
            Spacer()
            Button("Change scanner",action:change).buttonStyle(.link).disabled(direct.busy)
        }
        VStack(alignment:.leading,spacing:5) {
            Text(connectedName).font(.system(size:22,weight:.semibold,design:.rounded)).fixedSize(horizontal:false,vertical:true)
            Text([family,direct.profile.map { $0.feeder ? "Document feeder" : "Flatbed" }].compactMap { $0 }.joined(separator:" · ")).foregroundStyle(.secondary)
        }
        Divider()
        Group {
            if resolutions.count > 1 {
                Picker("Resolution",selection:$direct.dpi) {
                    ForEach(resolutions,id:\.self) { n in Text(n == 0 ? "Scanner default" : "\(n) dpi").tag(n) }
                }
            } else { LabeledContent("Resolution",value:direct.dpi > 0 ? "\(direct.dpi) dpi" : "Scanner default") }
            if modes.count > 1 {
                VStack(alignment:.leading,spacing:8) {
                    Text("Color mode")
                    Picker("Color mode",selection:$direct.color) {
                        ForEach(modes,id:\.self) { m in Text(modeName(m)).tag(m) }
                    }.labelsHidden().pickerStyle(.segmented)
                }
            } else { LabeledContent("Color mode",value:modeName(direct.color)) }
        }.disabled(direct.busy)
        if !direct.busy && !direct.message.isEmpty {
            Text(direct.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        if direct.busy {
            Button("Cancel Scan") { direct.cancel() }.controlSize(.large)
        } else {
            Button { direct.capture(model) } label: {
                Label(model.pages.isEmpty ? "Scan" : "Scan Next Page",systemImage:"scanner").frame(maxWidth:.infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(testing)
        }
    }
    private func modeName(_ value:String) -> String {
        switch value {
        case "RGB24": return "Color"
        case "Grayscale8": return "Grayscale"
        case "BlackAndWhite1": return "B&W"
        default: return "Default"
        }
    }
}

struct PrinterArt:View {
    let printer:Printer?
    var body:some View {
        Group {
            if let image = printer?.icon { Image(nsImage:image).resizable().scaledToFit() }
            else { Image(systemName:"printer.fill").font(.title2).foregroundStyle(.teal) }
        }.frame(width:36,height:36).accessibilityHidden(true)
    }
}

extension Printer {
    var scanBackend:String {
        let text = (name+" "+(options["printer-make-and-model"] ?? "")).lowercased()
        if text.contains("epson") { return "Epson" }
        if text.contains("canon") { return "Canon" }
        if ["xerox","samsung","dell"].contains(where:{ text.contains($0) }) { return "Xerox MFP" }
        return ""
    }
}

struct ManualScanner:View {
    @ObservedObject var direct:DirectScanner
    let printer:Printer?
    @ObservedObject var model:Studio
    let choose:(ScannerChoice)->Void
    @Environment(\.dismiss) var dismiss
    @State private var expanded = false
    private var address:String { direct.address.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var validAddress:Bool { (try? ScanLink.address(address,wsd:direct.method == "WSD")) != nil }
    private var methods:[String] {
        let vendor = printer?.scanBackend ?? ""
        let special = printer == nil ? ["Epson","Canon","Xerox MFP"] : vendor.isEmpty ? [] : [vendor]
        return ["Auto","AirScan","WSD"]+special
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                PrinterArt(printer:printer)
                Text(printer?.name ?? "Network scanner").font(.title2.weight(.semibold)).lineLimit(2)
            }
            if let p = printer {
                ForEach(model.devices.filter { (String(describing:$0.transportType).lowercased().contains("usb") == (p.connection == "USB")) && Studio.matches(p,$0.name ?? "") },id:\.self) { device in
                    Button("Use "+model.label(device)) {
                        choose(ScannerChoice(id:"native:"+(device.uuidString ?? String(describing:ObjectIdentifier(device))),title:p.name,detail:"macOS",route:.native(device)))
                        dismiss()
                    }.disabled(direct.busy)
                }
            }
            if printer?.connection == "USB" {
                Text("Connect the USB cable and wake the printer. When macOS finds its scanner, select it above. For Wi-Fi, choose the network printer instead.")
                Button(model.looking ? "Searching…" : "Search again") { model.retry() }.disabled(model.looking)
            } else {
                Text("Wake the printer and connect your Mac to the same network. Auto checks for a scanner without starting a scan.").fixedSize(horizontal:false,vertical:true)
                TextField("Printer IP or .local address",text:$direct.address).disabled(direct.busy)
                    .onChange(of:direct.address) { _,_ in if !direct.busy { direct.message = "" } }
                if address.isEmpty {
                    Text("On the printer, open Network or Wi-Fi settings and look for the IP address.").font(.callout).foregroundStyle(.secondary)
                }
                if !address.isEmpty && !validAddress {
                    Text("Enter a local IP address or a name like scanner.local.").font(.callout).foregroundStyle(.secondary)
                }
                DisclosureGroup("Connection options",isExpanded:$expanded) {
                    Picker("Method",selection:$direct.method) {
                        ForEach(methods,id:\.self) { mode in
                            Text(mode == "Xerox MFP" ? "Samsung / Xerox / Dell (beta)" : mode).tag(mode)
                        }
                    }.disabled(direct.busy)
                    Text("Try WSD if AirScan is off. Direct modes work on selected models only.").font(.caption).foregroundStyle(.secondary)
                }
                if !direct.message.isEmpty { Text(direct.message).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
            }
            HStack {
                Button("Cancel") { direct.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if direct.busy { ProgressView().controlSize(.small) }
                if printer?.connection != "USB" {
                    Button(direct.busy ? "Connecting…" : "Connect") { direct.connect(fallback:printer?.scanBackend ?? "Auto",title:printer?.name ?? "") }
                        .buttonStyle(.borderedProminent).disabled(direct.busy || !validAddress).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width:440).interactiveDismissDisabled(direct.busy).onAppear { direct.message = "" }
        .onChange(of:direct.connected) { _,ready in if ready { printer?.markSetup(direct.profile?.link.id ?? direct.vendor?.id ?? ""); dismiss() } }
    }
}
