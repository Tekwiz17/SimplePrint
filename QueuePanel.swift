import SwiftUI
import CoreText

struct QueueItem:Identifiable,Equatable {
    let id:Int32
    let title:String
    let state:Int
    let created:Int
    var status:String {
        switch state {
        case 3: return "Waiting"
        case 4: return "Held"
        case 5: return "Printing"
        case 6: return "Stopped"
        default: return "Pending"
        }
    }
    static func read(_ queue:String) throws -> [QueueItem] {
        var pointer:UnsafeMutablePointer<cups_job_t>?
        let n = cupsGetJobs(&pointer,queue,1,0)
        guard n >= 0 else { throw Failure("Couldn’t read this queue.") }
        guard let pointer else { return [] }
        defer { cupsFreeJobs(n,pointer) }
        return (0..<Int(n)).map {
            let job = pointer[$0]
            let name = job.title == nil ? "Untitled" : String(cString:job.title)
            return QueueItem(id:job.id,title:name,state:Int(job.state.rawValue),created:Int(job.creation_time))
        }
    }
}

extension Printer {
    var guidance:String? {
        switch status {
        case "Offline": return connection == "USB" ? "Reconnect the USB cable and turn on the printer." : "Check power and make sure the printer is on the same network as this Mac."
        case "Paper jam": return "Clear the jam using the printer’s instructions."
        case "Out of paper": return "Load the selected paper size and check the tray."
        case "Cover open": return "Close the printer cover."
        case "Replace ink or toner": return "Check the printer display for the empty supply."
        case "Paused","Jobs paused": return "Resolve the printer error, then use Check Connection to resume the queue."
        default: return nil
        }
    }
}

enum TestSheet {
    static func make(_ paper:String) throws -> Data {
        let data = NSMutableData()
        guard let stock = PaperStock.find(paper) else { throw Failure("Choose a paper size.") }
        var rect = CGRect(origin:.zero,size:stock.size)
        guard let sink = CGDataConsumer(data:data as CFMutableData),
              let ctx = CGContext(consumer:sink,mediaBox:&rect,nil) else { throw Failure("Couldn’t create the test page.") }
        ctx.beginPDFPage(nil)
        let zoom = min(rect.width/612,rect.height/792)
        ctx.translateBy(x:(rect.width-612*zoom)/2,y:(rect.height-792*zoom)/2)
        ctx.scaleBy(x:zoom,y:zoom)
        func line(_ text:String,_ y:CGFloat,_ size:CGFloat) {
            ctx.textPosition = CGPoint(x:48,y:y)
            let font = CTFontCreateWithName("Helvetica" as CFString,size,nil)
            let string = NSAttributedString(string:text,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font])
            CTLineDraw(CTLineCreateWithAttributedString(string),ctx)
        }
        line("SimplePrint",705,26)
        line("Printer test   /   " + stock.title,678,12)
        line("Color and gray",608,15)
        for (i,color) in [(0.0,0.65,0.88),(0.9,0.0,0.44),(1.0,0.85,0.0),(0.0,0.0,0.0)].enumerated() {
            ctx.setFillColor(red:color.0,green:color.1,blue:color.2,alpha:1)
            ctx.fill(CGRect(x:48+i*125,y:552,width:119,height:38))
        }
        for i in 0..<10 {
            ctx.setFillColor(gray:CGFloat(i)/10,alpha:1)
            ctx.fill(CGRect(x:48+i*50,y:515,width:44,height:24))
        }
        ctx.setFillColor(gray:0,alpha:1)
        line("Fine lines",450,15)
        for i in 0..<20 {
            ctx.fill(CGRect(x:48,y:430-i*4,width:245,height:1))
            ctx.fill(CGRect(x:310+i*12,y:354,width:1,height:77))
        }
        line("Text clarity",295,15)
        for i in 0..<4 { line("Aa Bb Cc   0123456789   /   SimplePrint",CGFloat(262-i*30),CGFloat(8+i*2)) }
        line("Check for missing lines, uneven shading and blurred text.",84,11)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }
}

struct QueuePanel:View {
    let queue:Printer
    @Environment(\.dismiss) var dismiss
    @AppStorage("paper") var paper = "Letter"
    @State private var current:Printer?
    @State private var items:[QueueItem] = []
    @State private var busy = false
    @State private var loaded = false
    @State private var message = ""
    @State private var revision = UUID()
    @State private var target:QueueItem?
    @State private var confirming = false
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                VStack(alignment:.leading) {
                    Text(queue.name).font(.title2.bold())
                    Text(current?.status ?? (loaded ? "Unavailable" : "Checking…")).foregroundStyle(.secondary)
                }
                Spacer()
                Button { revision = UUID() } label: { Image(systemName:"arrow.clockwise") }.help("Refresh queue")
            }
            if let hint = current?.guidance { Text(hint) }
            Text("My active jobs").font(.headline)
            List(items) { item in
                HStack {
                    VStack(alignment:.leading) {
                        Text(item.title).lineLimit(1)
                        Text("#\(item.id) · \(item.status)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.state == 3 || item.state == 4 {
                        Button(item.state == 4 ? "Release" : "Hold") { perform(item,false) }
                    }
                    Button("Cancel…") { target = item; confirming = true }
                }.padding(.vertical,5)
            }.overlay {
                if items.isEmpty && loaded { Text(current == nil ? "Queue unavailable" : "No active jobs").foregroundStyle(.secondary) }
            }
            if !message.isEmpty { Text(message).textSelection(.enabled).lineLimit(4) }
            HStack {
                Button("Print test page…") { target = nil; confirming = true }.disabled(current?.available != true)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width:520,height:430).disabled(busy)
        .alert(target == nil ? "Print one test page?" : "Cancel this print job?",isPresented:$confirming) {
            Button("Keep queue unchanged",role:.cancel) {}
            if let target {
                Button("Cancel Job",role:.destructive) { perform(target,true) }
            } else { Button("Print") { perform(nil,false) } }
        } message: { Text(target?.title ?? "\(queue.name) · \(paper) · One color sheet") }
        .task(id:revision) {
            while !Task.isCancelled {
                let id = queue.id
                let result = await Task.detached(priority:.utility) {
                    (printers().first{$0.id == id},try? QueueItem.read(id))
                }.value
                guard !Task.isCancelled else { return }
                current = result.1 == nil ? nil : result.0
                items = current == nil ? [] : result.1 ?? []
                loaded = true
                try? await Task.sleep(nanoseconds:3_000_000_000)
            }
        }
    }
    func perform(_ job:QueueItem?,_ cancel:Bool) {
        let id = queue.id
        let size = paper
        let original = queue.address
        busy = true
        message = ""
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                guard let p = printers().first(where:{$0.id == id && $0.address == original}) else { throw Failure("The destination changed. Reopen the queue.") }
                if let job {
                    guard try QueueItem.read(id).contains(where:{$0.id == job.id && $0.created == job.created && (cancel || $0.state == job.state)}) else { throw Failure("Job changed or finished. Check the refreshed list.") }
                    let key = "\(id)-\(job.id)"
                    if cancel { try run("/usr/bin/cancel",[key]) }
                    else { try run("/usr/bin/lp",["-i",key,"-H",job.state == 4 ? "resume" : "hold"]) }
                } else {
                    guard p.available else { throw Failure("Printer unavailable.") }
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
                    try TestSheet.make(size).write(to:url,options:.withoutOverwriting)
                    defer { try? FileManager.default.removeItem(at:url) }
                    let driver = JobDriver(queue:id)
                    let token = try PaperStock.media(size,driver.options)
                    try run("/usr/bin/lp",["-d",id,"-n","1","-t","SimplePrint test","-o","media="+token,"-o","sides=one-sided"] + driver.colorArguments(mono:p.monoOnly) + [url.path])
                }
                DispatchQueue.main.async { message = job == nil ? "Test page submitted." : "Queue updated."; busy = false; revision = UUID() }
            } catch {
                DispatchQueue.main.async { message = error.localizedDescription; busy = false; revision = UUID() }
            }
        }
    }
}
