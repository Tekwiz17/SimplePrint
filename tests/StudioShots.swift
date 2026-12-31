// Compiled only into disposable screenshot executables on GitHub-hosted Macs.
import AppKit
import PDFKit

enum StudioShots {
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
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(3) }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        // PDFKit uses tiled layers that cacheDisplay can omit on virtual Macs.
        // Ask PDFKit for the actual visible pages and their on-screen geometry.
        func drawPages(_ child:NSView) {
            guard let pdf = child as? PDFView else {
                child.subviews.forEach { drawPages($0) }
                return
            }
            let viewport = pdf.convert(pdf.visibleRect,to:view)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect:viewport).addClip()
            for page in pdf.visiblePages {
                let rect = pdf.convert(pdf.convert(page.bounds(for:pdf.displayBox),from:page),to:view)
                guard rect.intersects(viewport),rect.width>10,rect.height>10 else { continue }
                let size = NSSize(width:rect.width*2,height:rect.height*2)
                let image = page.thumbnail(of:size,for:pdf.displayBox)
                image.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        if let graphics = NSGraphicsContext(bitmapImageRep:bitmap) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let scale = NSAffineTransform()
            scale.scaleX(by:CGFloat(bitmap.pixelsWide)/view.bounds.width,yBy:CGFloat(bitmap.pixelsHigh)/view.bounds.height)
            if view.isFlipped {
                scale.translateX(by:0,yBy:view.bounds.height)
                scale.scaleX(by:1,yBy:-1)
            }
            scale.concat()
            drawPages(view)
            NSGraphicsContext.restoreGraphicsState()
        }
        let folder = URL(fileURLWithPath:CommandLine.arguments.last!,isDirectory:true)
        try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
    }
}
