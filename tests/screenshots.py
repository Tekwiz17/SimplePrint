"""Create and check the complete native tour set without altering the release build."""
import platform, shlex, shutil, subprocess, tempfile
from pathlib import Path
from PIL import Image, ImageChops, ImageStat

names = ('destination', 'print', 'scan', 'preview', 'review')

def validate(folder):
    frames = []
    for name in names:
        with Image.open(folder / (name+'.png')) as im:
            assert im.width >= 900 and im.height >= 600 and 1.1 < im.width/im.height < 2, name
            frame = im.convert('RGB').resize((240,160))
            print(name,ImageStat.Stat(frame).stddev,flush=True)
            assert min(ImageStat.Stat(frame).stddev)>15, name+' empty'
            for previous in frames:
                diff = ImageChops.difference(frame,previous).convert('L')
                changed = sum(diff.histogram()[20:]) / (diff.width*diff.height)
                print(name,'changed area',round(changed,4),flush=True)
                # Page controls change a localized area of the window.
                assert changed > 0.012, name+' duplicate'
            frames.append(frame)
            if name != 'scan':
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
            # The helper runs in its own signed staging bundle.
            shutil.rmtree(bundle/"Contents/Helpers/SimpleScan.app")
        binary = bundle/'Contents/MacOS'/app
        binary.unlink(missing_ok=True)
        args = shlex.split(line.replace('$cpu',cpu))
        args = args[:args.index('-o')]
        if '-O' in args: args.remove('-O')
        subprocess.run(args+['-D','STUDIO_SHOTS','tests/StudioShots.swift','-o',binary],check=True)
        subprocess.run(['codesign','--force','--sign','-',bundle],check=True)
        for flags in ([['--window-test']] if scan else [[],['--edit']]):
            subprocess.run([binary,*flags,folder],check=True,timeout=30)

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
