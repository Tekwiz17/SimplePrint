"""Create and check the complete native tour set without altering the release build."""
import platform, shlex, shutil, subprocess, tempfile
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
            ('.sheet(isPresented:$manual) {','''.overlay {
            if StudioShots.mode == "methods" {
                ManualScanner(direct:DirectScanner(),printer:nil,model:model,choose:choose)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16)).shadow(radius:18)
            }
        }
        .sheet(isPresented:$manual) {'''),('@State private var expanded = false','@State private var expanded = StudioShots.mode == "methods"'))
        return
    template = Path('main.swift').read_text().split('application.finishLaunching()\nUserDefaults.standard.register',1)[1].split('application.run()',1)[0]
    patch('main.swift',('UserDefaults.standard.register'+template,'''let sceneName = StudioShots.mode
let studio = Printer(id:"Studio_Printer",options:["printer-info":"Studio Printer","printer-make-and-model":"Epson ET-2850","device-uri":"ipp://studio.local","printer-state":"3","printer-is-accepting-jobs":"true","marker-names":"Black,Cyan,Magenta,Yellow","marker-levels":"82,61,74,48"],standard:true)
var usbOptions = studio.options
usbOptions["device-uri"] = "usb://Studio"
let cable = Printer(id:"Studio_USB",options:usbOptions,standard:false)
let sampleDevices = sceneName == "routes" ? [studio,cable] : [studio]
UserDefaults.standard.register(defaults:["printer":studio.id,studio.pairKey(cable):true])
if ["destination","routes","print","advanced","paper"].contains(sceneName) {
    let document = StudioShots.document()
    let panel = app.beginJob()
    app.show(document,document.dataRepresentation()!,in:panel,discovery:Task { sampleDevices },times:PreviewTimes())
    DispatchQueue.main.asyncAfter(deadline:.now()+1.3) {
        StudioShots.save(panel,sceneName)
        exit(0)
    }
} else {
    try? StyleLibrary.shared.data.insert("Double-sided notes",PrintStyle(Format(),duplex:true))
    NSApp.applicationIconImage = NSImage(contentsOf:Bundle.main.url(forResource:"AppIcon",withExtension:"icns")!)
    app.settings()
    app.prefs!.setContentSize(NSSize(width:940,height:704))
    DispatchQueue.main.asyncAfter(deadline:.now()+1.3) {
        StudioShots.save(app.prefs!,sceneName)
        exit(0)
    }
}
'''))
    patch('Updater.swift',('queueStatus = await Task.detached { !installed() ? "Not installed" : needsUpdate() ? "Update in General" : "Current" }.value','queueStatus = "Current"'))
    # AppKit bitmap caching skips the system split view's glass sidebar.
    # Keep the native list and detail content in a non-vibrant container.
    patch('Settings.swift',
        ('NavigationSplitView(columnVisibility:$columns) {','HStack(spacing:0) {'),
        ('.toolbar(removing:.sidebarToggle).listStyle(.sidebar)', '.listStyle(.inset)'),
        ('}.navigationSplitViewColumnWidth(min:190,ideal:205,max:250)\n        } detail: {','}.frame(width:205)\n            Divider()'),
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
    patch('PrinterWizard.swift',('.task(id:refreshID) {','.task(id:refreshID) { waiting = false; if !sceneName.isEmpty { return }'))
    patch('PrintDialog.swift',('@State var expanded = false','@State var expanded = ["advanced","paper"].contains(sceneName)'),
        ('}.padding(4)\n                }\n                Divider()', '}.padding(4)\n                }.defaultScrollAnchor(sceneName == "advanced" ? .bottom : .top)\n                Divider()'),
        ('         .onChange(of:name,initial:true)', '''         .overlay {
             if sceneName == "paper" {
                 PaperPicker(paper:$format.paper).shotList.background(.regularMaterial,in:RoundedRectangle(cornerRadius:16)).shadow(radius:14)
             }
         }
         .onChange(of:name,initial:true)'''),
        ('if name.isEmpty {\n                PaperPicker','if sceneName == "paper" { EmptyView() } else if name.isEmpty {\n                PaperPicker'))
    paper = Path('DeviceOptions.swift').read_text().split('    var body:some View {',1)[1].split('        }.onChange(of:scope,initial:true)',1)[0]

    panel = paper.split('.popover(isPresented:$open) {',1)[1].rsplit('}',1)[0]
    patch('DeviceOptions.swift',('    var body:some View {','    var shotList:some View {'+panel+'    }\n    var body:some View {'))

prints = 'destination routes print paper advanced general presets add ink drivers driver-detail diagnostics updates about'.split()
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
            if name in ('destination','print','preview','review'):
                # Require the colored lake illustration, including the PDFKit layer.
                region = frame.crop((20,15,136 if name in ('destination','print') else 212,132))
                lake = sum(b-r>45 and g>r and b>85 for r,g,b in region.getdata())
                sun = sum(r>195 and 65<g<195 and b<95 for r,g,b in region.getdata())
                print(name,'lake and sun',lake,sun,flush=True)
                assert lake > (120 if name=='print' else 300) and sun>12, name+' missing page'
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
    def capture(line):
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
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=2) as pool:
        list(pool.map(capture,commands))

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        run(folder)
        validate(folder)
        for name in names:
            shutil.copyfile(folder/(name+'.webp'),Path('site')/(name+'.webp'))
