"""Create and check the complete native tour set without altering the release build."""
import os, platform, shlex, shutil, socket, subprocess, tempfile
from pathlib import Path
from PIL import Image, ImageChops, ImageStat

# Stage only disposable copies. These edits select existing native views and
# seed their state without adding demo branches to the distributed apps.
def stage(args, folder, scan):
    def patch(file, *edits):
        src = Path(file).read_text()
        for old,new in edits:
            if old not in src: raise ValueError(file+' changed: '+old[:42])
            src = src.replace(old,new,1)
        out = folder/file
        out.write_text(src)
        args[args.index(file)] = str(out)
    if scan:
        # Give every capture its own window, independent of SwiftUI scene restoration.
        patch('SimpleScan.swift',
            ('@main struct SimpleScan:App {','''@main struct CaptureScan {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        application.finishLaunching()
        let window = NSWindow(contentViewController:NSHostingController(rootView:Workspace(model:Studio())))
        window.title = "SimpleScan"
        window.setContentSize(NSSize(width:1060,height:720))
        window.center()
        window.makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps:true)
        withExtendedLifetime(window) { application.run() }
    }
}
struct SimpleScan:App {'''),
            ('direct.displayName = "Office scanner"', 'direct.displayName = "Studio Printer"'),
            ('StudioShots.save(window,"scan")','''if ["connect","methods"].contains(StudioShots.mode) {
                        StudioShots.save(window,StudioShots.mode)
                        exit(0)
                    }
                    StudioShots.save(window,"scan")
                    direct.busy = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                    StudioShots.save(window,"scanning")
                    direct.busy = false'''),
            ('StudioShots.save(window,"preview")','''if StudioShots.mode == "crop" { StudioShots.save(window,"crop"); exit(0) }
                        StudioShots.save(window,"preview")'''),
            ('                #else\n                DispatchQueue.main.asyncAfter(deadline:.now()+1.2)', '                    }\n                #else\n                DispatchQueue.main.asyncAfter(deadline:.now()+1.2)'))
        patch('NetworkPanel.swift',
            ('profile != nil || vendor != nil','!["connect","methods"].contains(StudioShots.mode) && (profile != nil || vendor != nil)'),
            ('@State private var cropping = false','@State private var cropping = StudioShots.mode == "crop"'))
        patch('ScanDesk.swift',
            ('.disabled(testing)', ''),
            ('{ catalog.choices(model,direct) }','''{
        if let profile = direct.profile {
            return [ScannerChoice(id:profile.link.id,title:direct.displayName,detail:"SimplePrint · AirScan",route:.direct(profile))]
        }
        return []
    }'''),
            ('.sheet(isPresented:$manual) {','''.onAppear {
            if StudioShots.mode == "methods" {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.7) { direct.address = "studio.local"; manual = true }
            }
        }
        .sheet(isPresented:$manual) {'''),
            ('@State private var expanded = false','@State private var expanded = StudioShots.mode == "methods"'))
        return
    template = Path('main.swift').read_text().split('application.finishLaunching()\nUserDefaults.standard.register',1)[1].split('application.run()',1)[0]
    patch('main.swift',('UserDefaults.standard.register'+template,'''let sceneName = StudioShots.mode
let studio = Printer(id:"Studio_Printer",options:["printer-info":"Studio Printer","printer-make-and-model":"Epson ET-2850","device-uri":"ipp://studio.local","printer-state":"3","printer-is-accepting-jobs":"true","marker-names":"Black,Cyan,Magenta,Yellow","marker-levels":"82,61,74,48"],standard:true)
var usbOptions = studio.options
usbOptions["device-uri"] = "usb://Studio"
let cable = Printer(id:"Studio_USB",options:usbOptions,standard:false)
let sampleDevices = sceneName == "routes" ? [studio,cable] : [studio]
UserDefaults.standard.register(defaults:["printer":studio.id,studio.pairKey(cable):true])
if sceneName == "start" {
    let document = StudioShots.document()
    let host = NSWindow(contentRect:NSMakeRect(0,0,940,645),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
    let pdf = PDFView()
    pdf.document = document
    pdf.autoScales = true
    host.contentView = pdf
    host.title = "North Shore.pdf"
    host.center()
    host.makeKeyAndOrderFront(nil)
    application.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
        let info = NSPrintInfo.shared
        guard let queue = NSPrinter(name:"SimplePrint") else { exit(8) }
        info.printer = queue
        guard let job = document.printOperation(for:info,scalingMode:.pageScaleToFit,autoRotate:true) else { exit(9) }
        job.jobTitle = host.title
        job.showsPrintPanel = true
        job.runModal(for:host,delegate:nil,didRun:nil,contextInfo:nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+4) {
            StudioShots.save(host,sceneName)
            exit(0)
        }
    }
} else if ["destination","routes","print","advanced","paper"].contains(sceneName) {
    let document = StudioShots.document()
    let panel = app.beginJob()
    app.show(document,document.dataRepresentation()!,in:panel,discovery:Task { sampleDevices },times:PreviewTimes())
    DispatchQueue.main.asyncAfter(deadline:.now()+2.1) {
        StudioShots.fit(panel)
        DispatchQueue.main.asyncAfter(deadline:.now()+2.4) {
            StudioShots.save(panel,sceneName)
            exit(0)
        }
    }
} else {
    try? StyleLibrary.shared.data.insert("Double-sided notes",PrintStyle(Format(),duplex:true))
    NSApp.applicationIconImage = NSImage(contentsOf:Bundle.main.url(forResource:"AppIcon",withExtension:"icns")!)
    app.settings()
    app.prefs!.setContentSize(NSSize(width:940,height:744))
    DispatchQueue.main.asyncAfter(deadline:.now()+2.1) {
        StudioShots.save(app.prefs!,sceneName)
        exit(0)
    }
}
'''))
    patch('Updater.swift',('queueStatus = await Task.detached { !installed() ? "Not installed" : needsUpdate() ? "Update in General" : "Current" }.value','queueStatus = "Current"'))
    patch('Settings.swift',
        ('Form { content }.formStyle(.grouped)', 'Form { content }.formStyle(.grouped).defaultScrollAnchor(sceneName == "general" ? .bottom : .top)'),
        ('var pane:Pane? = .general','var pane:Pane? = ["ink":Pane.printers,"driver-detail":Pane.drivers][sceneName] ?? Pane.allCases.first { $0.rawValue.lowercased().hasPrefix(sceneName) } ?? .general'),
        ('var queue = VirtualQueue.read()', 'var queue = VirtualQueue.optimized'),
        ('var ppdPending = definitionChanged()', 'var ppdPending = false'),
        ('DisclosureGroup {\n                    Button("Rename','DisclosureGroup(isExpanded:.constant(true)) {\n                    Button("Rename'),
        ('.task(id:refreshID) {\n            while', '''.task(id:refreshID) {
            list = sampleDevices
            receiver = "Listening"
            loading = false
            if sceneName == "driver-detail" { driverStore.selected = studio.driverRecord ?? DriverRecord.catalog.first }
            if !sceneName.isEmpty { return }
            while'''))
    patch('VendorInstaller.swift',('@State private var expanded = false','@State private var expanded = sceneName == "driver-detail"'))
    patch('PrinterWizard.swift',
        ('@State private var address = ""','@State private var address = "studio.local"'),
        ('@State private var label = ""','@State private var label = "Studio Printer"'),
        ('.task(id:refreshID) {','.task(id:refreshID) { waiting = false; if !sceneName.isEmpty { return }'))
    patch('PrintDialog.swift',
        ('.onChange(of:format.paper)', '''.onAppear {
            if sceneName == "advanced" {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { format.perSheet = 2 }
            }
        }
        .onChange(of:format.paper)'''),
        ('@State var expanded = false','@State var expanded = ["advanced","paper"].contains(sceneName)'),
        ('}.padding(4)\n                }\n                Divider()', '}.padding(4)\n                }.defaultScrollAnchor(sceneName == "advanced" ? .bottom : .top)\n                Divider()'),
        ('.popover(isPresented:$showing)', '''.onAppear {
                    if sceneName == "destination" {
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { showing = true }
                    }
                }.popover(isPresented:$showing)'''))
    patch('DeviceOptions.swift',('.popover(isPresented:$open)', '''.onAppear {
                if sceneName == "paper" {
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { open = true }
                }
            }.popover(isPresented:$open)'''))

prints = 'start destination routes print paper advanced general presets add ink drivers driver-detail diagnostics updates about'.split()
scans = 'connect methods scan scanning preview crop review'.split()
names = prints+scans

def validate(folder):
    frames = []
    for name in names:
        with Image.open(folder / (name+'.png')) as im:
            assert im.width >= 820 and im.height >= 600 and 1.1 < im.width/im.height < 2, name
            frame = im.convert('RGB').resize((240,160))
            print(name,ImageStat.Stat(frame).stddev,flush=True)
            assert max(ImageStat.Stat(frame).stddev)>12, name+' empty'
            if name in prints[prints.index('general'):]:
                sidebar = frame.crop((6,12,49,115)).convert('L')
                assert sum(sidebar.histogram()[:190]) > 40, name+' missing sidebar'
            for other,previous in zip(names,frames):
                diff = ImageChops.difference(frame,previous).convert('L')
                changed = sum(diff.histogram()[20:]) / (diff.width*diff.height)
                print(name,'changed area',round(changed,4),flush=True)
                # Page controls change a localized area of the window.
                threshold = 0.04 if (other,name) == ('connect','scan') else 0.006
                assert changed > threshold, name+' duplicates '+other
            frames.append(frame)
            if name in ('start','destination','print','preview','review'):
                # Require the colored lake illustration, including the PDFKit layer.
                region = frame.crop((20,15,136 if name in ('destination','print') else 212,132))
                lake = sum(b-r>45 and g>r and b>85 for r,g,b in region.getdata())
                sun = sum(r>195 and 65<g<195 and b<95 for r,g,b in region.getdata())
                print(name,'lake and sun',lake,sun,flush=True)
                assert lake > (120 if name in ('print','start') else 300) and sun>12, name+' missing page'
            out = folder/(name+'.webp')
            im.thumbnail((2200,1600))
            im.save(out, quality=93, method=5)
            with Image.open(out) as check:
                check.load()
                assert check.size == im.size and check.format == "WEBP"
            print(name,im.size,out.stat().st_size,flush=True)

def run(folder):
    cpu = platform.machine()
    # Reuse the production source lists and headers. Never launch or modify the signed archive.
    commands = [line for line in Path('build.sh').read_text().splitlines() if line.strip().startswith('swiftc ')]
    assert len(commands)==2
    def compile_bundle(line):
        scan = 'SimpleScan.swift' in line
        app = 'SimpleScan' if scan else 'SimplePrint'
        original = Path('SimplePrint.app')
        if scan: original /= 'Contents/Helpers/SimpleScan.app'
        bundle = folder/(app+'.app')
        shutil.copytree(original,bundle,symlinks=True)
        if not scan:
            icon = bundle/'Contents/Resources/AppIcon.icns'
            if not icon.exists():
                subprocess.run(['swift',Path('Icon.swift').resolve()],cwd=folder,check=True)
                subprocess.run(['iconutil','-c','icns',folder/'AppIcon.iconset','-o',icon],check=True)
            # The helper runs in its own signed staging bundle.
            shutil.rmtree(bundle/"Contents/Helpers/SimpleScan.app")
        binary = bundle/'Contents/MacOS'/app
        binary.unlink(missing_ok=True)
        args = shlex.split(line.replace('$cpu',cpu))
        args = args[:args.index('-o')]
        if '-O' in args: args.remove('-O')
        stage(args,folder,scan)
        subprocess.run(args+['-j','3','-D','STUDIO_SHOTS','tests/StudioShots.swift','-o',binary],check=True)
        subprocess.run(['codesign','--force','--sign','-',bundle],check=True)
        return binary,scan
    # Compile concurrently, then give each app exclusive foreground focus.
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=2) as pool:
        bundles = list(pool.map(compile_bundle,commands))
    for binary,scan in bundles:
        for mode in (['connect','methods','crop','scan'] if scan else prints):
            flags = ['--window-test'] if scan else (['--edit'] if mode=='print' else [])
            print("Starting",mode,flush=True)
            with subprocess.Popen([binary,*flags,mode,folder]) as proc:
                try:
                    code = proc.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    subprocess.run(['sample',str(proc.pid),'1','-file',str(folder/'stack.txt')])
                    if (folder/'stack.txt').exists():
                        print((folder/'stack.txt').read_text().split('Call graph:')[-1][:5000],flush=True)
                    proc.kill()
                    raise
                if code: raise subprocess.CalledProcessError(code,proc.args)
    # Exercise launchd teardown and re-registration twice on a clean CI Mac.
    # A successful bind confirms bootout released the reserved loopback port.
    if os.environ.get("GITHUB_ACTIONS") == "true":
        activation = Path(__file__).with_name("activation.py").resolve()
        for cycle in range(2):
            subprocess.run(["python3",str(activation)],cwd=folder,check=True,timeout=45)
            with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as probe:
                probe.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
                probe.bind(("127.0.0.1",49371))
            print(f"launchd teardown/re-bootstrap cycle {cycle+1} passed",flush=True)


if __name__=='__main__':
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        run(folder)
        validate(folder)
        for name in names:
            shutil.copyfile(folder/(name+'.webp'),Path('site')/(name+'.webp'))
