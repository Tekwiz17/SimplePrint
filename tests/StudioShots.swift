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
        // Fit the first page before WindowServer composites the PDFKit layers.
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
        }
        if name != "start" { prepare(view) }
        view.displayIfNeeded()
        // Allow the transient PDF page indicator and scroll bars to fade.
        RunLoop.main.run(until:Date(timeIntervalSinceNow:["destination","routes","print","paper","advanced"].contains(name) ? 2.3 : 0.25))
        let folder = URL(fileURLWithPath:CommandLine.arguments.last!,isDirectory:true)
        // On macOS 26, screencapture -l includes the owning window when
        // targeting its sheet or popover. Capture this group exactly once.
        var target = window
        if ["start","destination","paper","methods"].contains(name) {
            let popup = window.attachedSheet ?? NSApp.windows.first {
                $0 !== window && $0.isVisible && $0.frame.width > 240 && $0.frame.height > 95
                    && $0.frame.intersects(window.frame) && $0.alphaValue > 0
                    && String(describing:type(of:$0)).contains("Popover")
            }
            guard let child = popup else { fatalError("Missing native panel for "+name) }
            print("layer",name,type(of:child),child.frame)
            target = child
        }
        let output = folder.appendingPathComponent(name+".png")
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
        task.arguments = ["-x","-o","-l",String(target.windowNumber),output.path]
        try! task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { exit(6) }
    }
}
