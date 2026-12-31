// Compiled only into disposable screenshot executables on GitHub-hosted Macs.
import AppKit
import PDFKit

enum StudioShots {
    static let mode = CommandLine.arguments.dropLast().last ?? ""
    static func document() -> PDFDocument {
        let pdf = PDFDocument()
        for (i,title) in ["North Shore","Lake Erie","Oak Island"].enumerated() {
            let art = NSImage(size:NSSize(width:612,height:792))
            art.lockFocus()
            NSColor.white.setFill()
            NSRect(x:0,y:0,width:612,height:792).fill()
            func line(_ text:String,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight) {
                (text as NSString).draw(at:NSPoint(x:50,y:y),withAttributes:[
                    .font:NSFont.systemFont(ofSize:size,weight:weight),
                    .foregroundColor:NSColor(calibratedRed:0.04,green:0.17,blue:0.25,alpha:1)])
            }
            line("FIELD NOTES     /     GREAT LAKES                                 0\(i+1)",720,15,.bold)
            line(title,598,76,.bold)
            line("A weekend along the water",555,26,.medium)
            NSColor(calibratedRed:0.78,green:0.93,blue:0.98,alpha:1).setFill()
            NSRect(x:50,y:155,width:512,height:350).fill()
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn:NSRect(x:CGFloat(338-i*80),y:328,width:130,height:130)).fill()
            for j in 0...4 {
                let ridge = NSBezierPath()
                ridge.move(to:NSPoint(x:50,y:155))
                for x in 0...512 {
                    let y = Double(344-39*j) + 25*sin(Double(x)/95+Double(i+j))
                    ridge.line(to:NSPoint(x:Double(x+50),y:y))
                }
                ridge.line(to:NSPoint(x:562,y:155))
                ridge.close()
                NSColor(calibratedHue:0.49+CGFloat(j)*0.025,saturation:0.65,brightness:0.81-CGFloat(j)*0.11,alpha:1).setFill()
                ridge.fill()
            }
            line("Lakeside trails     /     Maps and observations",76,20,.medium)
            art.unlockFocus()
            pdf.insert(PDFPage(image:art)!,at:i)
        }
        return pdf
    }

    static func save(_ window:NSWindow,_ name:String) {
        guard let view = window.contentView?.superview, window.isVisible else { exit(2) }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        // PDFKit's tiled backing layers are omitted by cacheDisplay on virtual Macs.
        // Attach PDFKit's own page render inside the PDF view so AppKit handles
        // clipping and coordinate conversion, including flipped window frames.
        var tiles = [NSImageView]()
        func prepare(_ child:NSView) {
            guard let pdf = child as? PDFView else {
                child.subviews.forEach { prepare($0) }
                return
            }
            print(name,"viewport",pdf.bounds)
            if let first = pdf.document?.page(at:0) {
                let box = first.bounds(for:pdf.displayBox)
                pdf.autoScales = false
                pdf.scaleFactor = min((pdf.bounds.width-36)/box.width,(pdf.bounds.height-36)/box.height)
                pdf.go(to:first)
                pdf.layoutDocumentView()
            }
            for page in pdf.visiblePages {
                let rect = pdf.convert(page.bounds(for:pdf.displayBox),from:page)
                guard rect.intersects(pdf.visibleRect),rect.width>10,rect.height>10 else { continue }
                let tile = NSImageView(frame:rect)
                tile.imageScaling = .scaleAxesIndependently
                tile.image = page.thumbnail(of:NSSize(width:rect.width*2,height:rect.height*2),for:pdf.displayBox)
                pdf.clipsToBounds = true
                pdf.addSubview(tile)
                tiles.append(tile)
            }
        }
        prepare(view)
        defer { tiles.forEach { $0.removeFromSuperview() } }
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(3) }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let folder = URL(fileURLWithPath:CommandLine.arguments.last!,isDirectory:true)
        // SwiftUI presents sheets and popovers in separate AppKit windows.
        // Capture only this process's windows, preserving their screen offsets.
        let layered = ["start","destination","paper","methods"].contains(name)
        let candidates = NSApp.windows.filter {
            $0 !== window && $0.isVisible && $0.frame.width > 240 && $0.frame.height > 95
                && $0.frame.intersects(window.frame) && $0.alphaValue > 0
        }
        if layered {
            for w in candidates { print("layer",name,type(of:w),w.frame) }
        }
        let popup = window.attachedSheet ?? candidates.max {
            $0.frame.width*$0.frame.height < $1.frame.width*$1.frame.height
        }
        let output = folder.appendingPathComponent(name+".png")
        guard layered, let child = popup, let frame = child.contentView?.superview else {
            try! bitmap.representation(using:.png,properties:[:])!.write(to:output)
            return
        }
        frame.layoutSubtreeIfNeeded()
        frame.displayIfNeeded()
        let file = folder.appendingPathComponent(name+"-panel.png")
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
        task.arguments = ["-x","-o","-l",String(child.windowNumber),file.path]
        if (try? task.run()) != nil { task.waitUntilExit() }
        let panel:NSImage
        if let captured = NSImage(contentsOf:file) {
            panel = captured
        } else {
            print("capture: AppKit fallback",name)
            guard let rep = frame.bitmapImageRepForCachingDisplay(in:frame.bounds) else { exit(6) }
            frame.cacheDisplay(in:frame.bounds,to:rep)
            panel = NSImage(size:frame.bounds.size)
            panel.addRepresentation(rep)
        }
        let union = window.frame.union(child.frame)
        let canvas = NSImage(size:union.size)
        canvas.lockFocus()
        let base = NSImage(size:window.frame.size)
        base.addRepresentation(bitmap)
        base.draw(in:window.frame.offsetBy(dx:-union.minX,dy:-union.minY))
        if window.attachedSheet != nil {
            NSColor.black.withAlphaComponent(0.18).setFill()
            window.frame.offsetBy(dx:-union.minX,dy:-union.minY).fill()
        }
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 12
        shadow.shadowOffset = NSSize(width:0,height:-3)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
        shadow.set()
        panel.draw(in:child.frame.offsetBy(dx:-union.minX,dy:-union.minY))
        canvas.unlockFocus()
        let result = NSBitmapImageRep(data:canvas.tiffRepresentation!)!
        try! result.representation(using:.png,properties:[:])!.write(to:output)
        try! Data(name.utf8).write(to:folder.appendingPathComponent(name+".layer"))
    }
}
