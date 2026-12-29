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
    return !UnsafeRawBufferPointer(start:buffer,count:512*512).contains { $0 < 253 }
}

struct PageEdits:Equatable {
    var order:[Int] = []
    var overrides:[Int:Bool] = [:]
    mutating func move(_ id:Int, to target:Int, count:Int) {
        if order.isEmpty { order = Array(0..<count) }
        guard let a = order.firstIndex(of:id), let b = order.firstIndex(of:target) else { return }
        order.remove(at:a)
        order.insert(id,at:b)
    }
}

struct Format: Equatable {
    var edits = PageEdits()
    var skipped = Set<Int>()
    var economy = false
    func unchanged(_ doc:PDFDocument) -> Bool {
        guard self == Format() else { return false }
        for i in 0..<doc.pageCount {
            guard !Task.isCancelled, let page = doc.page(at:i), page.rotation == 0,
                  page.bounds(for:.cropBox) == CGRect(x:0,y:0,width:612,height:792),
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
        if parity == 1 || parity == 2 { ids = ids.filter { $0 % 2 == parity - 1 } }
        if !edits.overrides.isEmpty || !edits.order.isEmpty || !skipped.isEmpty {
            let eligible = Set(ids).subtracting(skipped)
            let sequence = edits.order.isEmpty ? Array(0..<doc.pageCount) : edits.order
            ids = sequence.filter { edits.overrides[$0] ?? eligible.contains($0) }
        }
        if reverse { ids.reverse() }
        return ids
    }
    func render(_ doc:PDFDocument) -> Data? {
        let ids = selection(doc)
        guard !ids.isEmpty else { return nil }
        let size = paper == "Letter" ? CGSize(width:612,height:792) : CGSize(width:595,height:842)
        var rect = CGRect(origin:.zero,size:landscape ? CGSize(width:size.height,height:size.width) : size)
        let data = NSMutableData()
        guard let sink = CGDataConsumer(data:data as CFMutableData),
              let ctx = CGContext(consumer:sink,mediaBox:&rect,nil) else { return nil }
        let short = Int(Double(perSheet).squareRoot())
        let long = perSheet / short
        let columns = landscape ? long : short
        let rows = landscape ? short : long
        let width = rect.width / CGFloat(columns)
        let height = rect.height / CGFloat(rows)
        for (index,id) in ids.enumerated() {
            guard !Task.isCancelled, let page = doc.page(at:id)?.pageRef else { return nil }
            let slot = index % perSheet
            if slot == 0 { ctx.beginPDFPage(nil) }
            let cell = CGRect(x:CGFloat(slot % columns)*width,y:CGFloat(rows-1-slot/columns)*height,width:width,height:height)
            let area = cell.insetBy(dx:width*(100-scale)/200,dy:height*(100-scale)/200)
            ctx.saveGState()
            ctx.clip(to:cell)
            ctx.concatenate(page.getDrawingTransform(.cropBox,rect:area,rotate:0,preserveAspectRatio:true))
            ctx.clip(to:page.getBoxRect(.cropBox))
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
        if defaults.string(forKey:"paper") == "A4" { f.paper = "A4" }
        return f
    }
}
