import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Network
import ServiceManagement

func pages(_ input:String, _ count:Int) -> [Int] {
    var set = IndexSet()
    for token in input.replacingOccurrences(of:"–",with:"-").components(separatedBy:",") {
        let parts = token.components(separatedBy:"-").map { $0.trimmingCharacters(in:.whitespaces) }
        guard parts.count <= 2, let a = Int(parts[0]), let b = Int(parts.last!),
              a > 0, a <= b, b <= count else { return [] }
        set.insert(integersIn:(a-1)..<b)
    }
    return Array(set)
}
enum FlipEdge:String, CaseIterable {
    case automatic, long, short
    func sides(twoSided:Bool, landscape:Bool) -> String {
        guard twoSided else { return "one-sided" }
        let shortEdge = self == .short || (self == .automatic && landscape)
        return shortEdge ? "two-sided-short-edge" : "two-sided-long-edge"
    }
}
// A conservative test: retain pages with text, annotations or even a small mark.
func looksBlank(_ page:PDFPage) -> Bool {
    guard page.annotations.isEmpty,
          (page.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
          let ref = page.pageRef,
          let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:512,
                              space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
          let buffer = ctx.data else { return false }
    let box = CGRect(x:0,y:0,width:512,height:512)
    ctx.setFillColor(gray:1,alpha:1)
    ctx.fill(box)
    ctx.concatenate(ref.getDrawingTransform(.cropBox,rect:box,rotate:0,preserveAspectRatio:true))
    ctx.drawPDFPage(ref)
    ctx.flush()
    return withExtendedLifetime(ctx) { !UnsafeRawBufferPointer(start:buffer,count:512*512).contains { $0 < 253 } }
}

struct SheetInsets:Codable,Equatable {
    var top = 0.0, bottom = 0.0, left = 0.0, right = 0.0
    var valid:Bool { [top,bottom,left,right].allSatisfy { (0...2).contains($0) } }
    func inside(_ sheet:CGRect) -> CGRect {
        CGRect(x:sheet.minX+left*72,y:sheet.minY+bottom*72,
               width:sheet.width-(left+right)*72,height:sheet.height-(top+bottom)*72)
    }
}

struct PageEdits:Equatable {
    var turns:[Int:Int] = [:]
    mutating func rotate(_ id:Int,by delta:Int) {
        let angle = ((turns[id] ?? 0)+delta+360)%360
        turns[id] = angle == 0 ? nil : angle
    }
    var order:[Int] = []
    var overrides:[Int:Bool] = [:]
    mutating func move(_ id:Int, to target:Int, count:Int) {
        if order.isEmpty { order = Array(0..<count) }
        guard let a = order.firstIndex(of:id), let b = order.firstIndex(of:target) else { return }
        order.remove(at:a)
        order.insert(id,at:b)
    }
}

func pageRanges(_ selection:[Int]) -> String {
    var runs = [String]()
    let ids = selection.sorted()
    var i = 0
    while i < ids.count {
        let first = ids[i]+1
        while i+1 < ids.count && ids[i+1] == ids[i]+1 { i += 1 }
        let last = ids[i]+1
        runs.append(first == last ? String(first) : "\(first)-\(last)")
        i += 1
    }
    return runs.joined(separator:", ")
}

func scalePercent(_ text:String) -> Double? {
    var raw = text.trimmingCharacters(in:.whitespaces)
    if raw.last == "%" { raw.removeLast() }
    guard let n = Int(raw.trimmingCharacters(in:.whitespaces)), (10...200).contains(n) else { return nil }
    return Double(n)
}

struct Format: Equatable {
    var margins = SheetInsets()
    var edits = PageEdits()
    var skipped = Set<Int>()
    var economy = false
    func unchanged(_ doc:PDFDocument) -> Bool {
        var plain = Format()
        plain.paper = paper
        plain.landscape = landscape
        guard self == plain, let stock = PaperStock.find(paper), stock.fits(margins,landscape:landscape) else { return false }
        let size = stock.size
        let target = CGRect(origin:.zero,size:landscape ? CGSize(width:size.height,height:size.width) : size)
        for i in 0..<doc.pageCount {
            guard !Task.isCancelled, let page = doc.page(at:i), page.rotation == 0,
                  page.bounds(for:.cropBox) == target,
                  page.bounds(for:.mediaBox) == page.bounds(for:.cropBox) else { return false }
        }
        return true
    }
    var landscape = false
    var paper = "Letter"
    var scale = 100.0
    var perSheet = 1
    func sheets(_ pages:Int, copies:Int, duplex:Bool) -> Int {
        let capacity = perSheet * (duplex ? 2 : 1)
        return ((pages + capacity - 1) / capacity) * copies
    }
    var mono = false
    var custom = false
    var range = ""
    var parity = 0
    var reverse = false
    func selection(_ doc:PDFDocument) -> [Int] {
        var ids = (custom || parity == 3) ? pages(range,doc.pageCount) : Array(0..<doc.pageCount)
        if ids.isEmpty && !range.isEmpty { return [] }
        if parity == 1 || parity == 2 { ids = ids.filter { $0 % 2 == parity - 1 } }
        if !edits.overrides.isEmpty || !edits.order.isEmpty || !skipped.isEmpty {
            let eligible = Set(ids).subtracting(skipped)
            let sequence = edits.order.isEmpty ? Array(0..<doc.pageCount) : edits.order
            ids = sequence.filter { edits.overrides[$0] ?? eligible.contains($0) }
        }
        if reverse { ids.reverse() }
        return ids
    }
    // Sample only the source area excluded by the layout, before ink saving.
    static func sourceBounds(_ page:CGPDFPage) -> CGRect {
        let crop = page.getBoxRect(.cropBox)
        return crop.isEmpty || crop.isInfinite ? page.getBoxRect(.mediaBox) : crop
    }
    static func losesMarks(_ page:CGPDFPage,transform:CGAffineTransform,cell:CGRect) -> Bool {
        let crop = sourceBounds(page)
        let visible = cell.applying(transform.inverted()).intersection(crop)
        if visible.insetBy(dx:-0.01,dy:-0.01).contains(crop) { return false }
        guard crop.width > 0, crop.height > 0,
              let context = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:512,
                    space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0),let pixels = context.data else { return true }
        context.setFillColor(gray:1,alpha:1)
        context.fill(CGRect(x:0,y:0,width:512,height:512))
        context.scaleBy(x:512/crop.width,y:512/crop.height)
        context.translateBy(x:-crop.minX,y:-crop.minY)
        context.drawPDFPage(page)
        context.flush()
        let safe = visible.offsetBy(dx:-crop.minX,dy:-crop.minY)
            .applying(CGAffineTransform(scaleX:512/crop.width,y:512/crop.height)).integral
        return withExtendedLifetime(context) {
            let bytes = UnsafeRawBufferPointer(start:pixels,count:512*512)
            for y in 0..<512 {
                let inRow = CGFloat(y) >= safe.minY && CGFloat(y) < safe.maxY
                for x in 0..<512 where bytes[y*512+x] < 251 {
                    if !inRow || CGFloat(x) < safe.minX || CGFloat(x) >= safe.maxX { return true }
                }
            }
            return false
        }
    }
    func render(_ doc:PDFDocument, clipped:((Int)->Void)? = nil) -> Data? {
        let ids = selection(doc)
        guard !ids.isEmpty else { return nil }
        guard let stock = PaperStock.find(paper), stock.fits(margins,landscape:landscape) else { return nil }
        let size = stock.size
        var rect = CGRect(origin:.zero,size:landscape ? CGSize(width:size.height,height:size.width) : size)
        let data = NSMutableData()
        guard let sink = CGDataConsumer(data:data as CFMutableData),
              let ctx = CGContext(consumer:sink,mediaBox:&rect,nil) else { return nil }
        let short = Int(Double(perSheet).squareRoot())
        let long = perSheet / short
        let columns = landscape ? long : short
        let rows = landscape ? short : long
        guard margins.valid else { return nil }
        let content = margins.inside(rect)
        let width = content.width / CGFloat(columns)
        let height = content.height / CGFloat(rows)
        for (index,id) in ids.enumerated() {
            guard !Task.isCancelled, let page = doc.page(at:id)?.pageRef else { return nil }
            let slot = index % perSheet
            if slot == 0 { ctx.beginPDFPage(nil) }
            let cell = CGRect(x:content.minX+CGFloat(slot % columns)*width,y:content.minY+CGFloat(rows-1-slot/columns)*height,width:width,height:height)
            let zoom = CGFloat(scale / 100)
            ctx.saveGState()
            ctx.clip(to:cell)
            let fit = page.getDrawingTransform(.cropBox,rect:cell,rotate:Int32(edits.turns[id] ?? 0),preserveAspectRatio:true)
            let transform = fit.concatenating(CGAffineTransform(a:zoom,b:0,c:0,d:zoom,
                tx:cell.midX*(1-zoom),ty:cell.midY*(1-zoom)))
            if scale > 100 && CommandLine.arguments.contains("--test") {
                FileHandle.standardError.write(Data("Source \(Self.sourceBounds(page)) transform \(transform) cell \(cell)\n".utf8))
            }
            if scale > 100, let clipped, Self.losesMarks(page,transform:transform,cell:cell) { clipped(id+1) }
            ctx.concatenate(transform)
            ctx.clip(to:Self.sourceBounds(page))
            ctx.drawPDFPage(page)
            ctx.restoreGState()
            if slot == perSheet-1 || index == ids.count-1 {
                if economy {
                    ctx.setFillColor(gray:1,alpha:0.22)
                    ctx.fill(rect)
                }
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        return data as Data
    }
}
func grayscalePDF(_ data:Data) throws -> Data {
    let failure = Failure("Couldn’t save this PDF in black and white.")
    let output = NSMutableData()
    guard let doc = PDFDocument(data:data),let sink = CGDataConsumer(data:output as CFMutableData),
          let pdf = CGContext(consumer:sink,mediaBox:nil,nil) else { throw failure }
    for index in 0..<doc.pageCount {
        try autoreleasepool {
            guard let page = doc.page(at:index)?.pageRef else { throw failure }
            var box = page.getBoxRect(.mediaBox)
            let bounds = NSData(bytes:&box,length:MemoryLayout<CGRect>.size)
            guard let bitmap = CGContext(data:nil,width:Int(box.width*3),height:Int(box.height*3),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else { throw failure }
            bitmap.scaleBy(x:3,y:3)
            bitmap.setFillColor(gray:1,alpha:1)
            bitmap.fill(box)
            bitmap.drawPDFPage(page)
            guard let image = bitmap.makeImage() else { throw failure }
            pdf.beginPDFPage([kCGPDFContextMediaBox as String:bounds] as CFDictionary)
            pdf.draw(image,in:box)
            pdf.endPDFPage()
        }
    }
    pdf.closePDF()
    return output as Data
}


extension Format {
    static func preferred(_ defaults:UserDefaults = .standard) -> Format {
        var f = Format()
        f.mono = defaults.bool(forKey:"mono")
        if let name = defaults.string(forKey:"paper"), PaperStock.find(name) != nil { f.paper = name }
        return f
    }
}
