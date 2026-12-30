import SwiftUI
import ImageCaptureCore

struct ScanDesk:View {
    @ObservedObject var model:Studio
    @ObservedObject var direct:DirectScanner
    @ObservedObject var catalog:ScannerList
    @AppStorage("scanAutoConnect") private var automatic = true
    @AppStorage("lastScannerChoice") private var saved = ""
    @State private var paused = false
    @State private var manual = false
    @State private var started = false
    @Environment(\.colorScheme) private var scheme
    private var testing:Bool { CommandLine.arguments.contains("--window-test") }
    private var connected:Bool { direct.connected || model.device != nil }
    private struct ProbeKey:Hashable { let sources:[ScanSource]; let revision:Int; let connected:Bool }
    private var checking:Bool { model.looking || direct.searching || catalog.probing }
    private var choices:[ScannerChoice] { catalog.choices(model,direct) }
    private var sources:[ScanSource] {
        ScanSource.sources(model.queues,model.resolved,saved:UserDefaults.standard.string(forKey:"scanAddress") ?? "",method:UserDefaults.standard.string(forKey:"scanMethod") ?? "Auto")
    }
    private var autoID:String {
        choices.map(\.id).joined(separator:"|")+String(automatic)+String(checking)+String(paused)+String(manual)+String(connected)+String(direct.busy)
    }
    private func choose(_ item:ScannerChoice) {
        paused = true
        direct.message = ""
        switch item.route {
        case .native(let device):
            model.device = device
            saved = item.id
        case .direct(let p): direct.select(p,name:item.title)
        case .vendor(let v): direct.pick(v)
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
                        Image(systemName:"scanner").foregroundStyle(.teal)
                        Text(model.label(device)).font(.headline).lineLimit(1)
                        Spacer()
                        Button("Change Scanner",action:change)
                    }.padding(12).glassPanel(16).padding(14)
                    Capture(studio:model,device:device)
                }
            } else {
                HStack(spacing:24) {
                    VStack(spacing:6) {
                        Platen(active:direct.busy || (!connected && checking),color:!connected || ["RGB24","Default"].contains(direct.color))
                            .frame(maxWidth:360,maxHeight:334)
                        if direct.connected {
                            Text(direct.busy ? "Scanning…" : (direct.profile?.feeder == true ? "Load the document feeder" : direct.vendor != nil ? "Place your document in the scanner" : "Place your document face down"))
                                .font(.title3.weight(.medium)).multilineTextAlignment(.center)
                            Text("Review each page before adding it.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth:.infinity)
                    VStack(alignment:.leading,spacing:17) {
                        if direct.connected { controls } else { setup }
                    }.padding(24).frame(width:365,alignment:.leading).glassPanel(26)
                .accessibilityElement(children:.contain)
                }.padding(.horizontal,32).padding(.vertical,20)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(backdrop)
        .sheet(isPresented:$manual) {
            ManualScanner(direct:direct)
        }
        .onAppear {
            guard !started, !testing, !connected else { return }
            started = true
            if !direct.searching { direct.discover() }
        }
        .task(id:ProbeKey(sources:sources,revision:catalog.revision,connected:connected)) {
            guard !testing, !connected else { return }
            await catalog.probe(sources)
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
        .onChange(of:automatic) { _,on in if on { paused = false } }
    }

    @ViewBuilder private var setup:some View {
        let options = choices
        Text(direct.busy ? "Connecting…" : !options.isEmpty ? "Choose a scanner" : checking ? "Finding scanners…" : "No scanners found")
            .font(.system(size:23,weight:.semibold,design:.rounded))
        if direct.busy {
            HStack { ProgressView().controlSize(.small); Text(direct.message); Spacer(); Button("Cancel") { direct.cancel() } }
        } else {
            if options.isEmpty {
                if model.networkBlocked {
                    Text("Allow SimpleScan to find devices on your local network.").foregroundStyle(.secondary)
                    Button("Open Local Network Settings…") { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!) }
                } else {
                    Text(checking ? "Checking SimplePrint, nearby scanners and USB." : "Wake your scanner and check that it’s on the same network as your Mac, or connect by USB.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            } else {
                ScrollView {
                    VStack(spacing:4) {
                        ForEach(options) { item in
                            Button { choose(item) } label: {
                                HStack(spacing:12) {
                                    Image(systemName:"scanner").font(.title2).foregroundStyle(.teal)
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(item.title).fontWeight(.medium).lineLimit(2)
                                        Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                    Spacer()
                                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                }.padding(10).background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height:min(216,CGFloat(options.count)*72))
            }
            if !direct.message.isEmpty { Text(direct.message).foregroundStyle(.secondary).font(.callout) }
            Toggle("Auto-connect",isOn:$automatic).toggleStyle(.switch).frame(maxWidth:.infinity,alignment:.leading)
                .help("Reconnect to your last scanner. On first use, select the only scanner found.")
            Divider()
            HStack {
                Button("Enter Address…") { manual = true }.buttonStyle(.link)
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button(action:retry) { Image(systemName:"arrow.clockwise").frame(width:24,height:22) }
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
                Label(direct.busy ? "Scanning" : "Connected",systemImage:"checkmark.circle.fill").foregroundStyle(.teal).fontWeight(.medium)
            }
            Spacer()
            Button("Change",action:change).buttonStyle(.link).disabled(direct.busy)
        }
        VStack(alignment:.leading,spacing:5) {
            Text(direct.displayName).font(.system(size:23,weight:.semibold,design:.rounded)).lineLimit(2)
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

struct ManualScanner:View {
    @ObservedObject var direct:DirectScanner
    @Environment(\.dismiss) var dismiss
    @FocusState var focused:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Connect by address").font(.title2.weight(.semibold))
            TextField("Printer IP, .local name or scanner URL",text:$direct.address).focused($focused).disabled(direct.busy)
            Picker("Method",selection:$direct.method) {
                ForEach(["Auto","Epson","Canon","WSD","AirScan"],id:\.self) { Text($0).tag($0) }
            }.disabled(direct.busy)
            if !direct.message.isEmpty { Text(direct.message).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel") { direct.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") { direct.connect() }.disabled(direct.busy || direct.address.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:390).onAppear { focused = true; direct.message = "" }
        .onChange(of:direct.connected) { _,ready in if ready { dismiss() } }
    }
}
