import Vision
import SwiftUI
import PDFKit

struct CropView:View {
    let item:Sheet
    let commit:(CGRect)->Void
    @State private var frame = CGRect(x:0,y:0,width:1,height:1)
    @State private var start:CGRect?
    @State private var finding = false
    @State private var missed = false
    @State private var image:NSImage?
    private func detect() {
        guard let cg = image?.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return }
        finding = true
        missed = false
        Task {
            let result = await Task.detached(priority:.userInitiated) { () -> CGRect? in
                let request = VNDetectDocumentSegmentationRequest()
                let handler = VNImageRequestHandler(cgImage:cg,options:[:])
                try? handler.perform([request])
                if let box = request.results?.first?.boundingBox, let crop = Self.cropBounds(box) { return crop }
                let rectangles = VNDetectRectanglesRequest()
                rectangles.minimumConfidence = 0.65
                rectangles.minimumAspectRatio = 0.25
                rectangles.maximumObservations = 6
                rectangles.minimumSize = 0.2
                try? handler.perform([rectangles])
                return rectangles.results?.compactMap { Self.cropBounds($0.boundingBox) }
                    .max { $0.width*$0.height < $1.width*$1.height }
            }.value
            finding = false
            if let result { frame = result } else { missed = true }
        }
    }
    nonisolated static func cropBounds(_ box:CGRect) -> CGRect? {
        guard box.width > 0.08, box.height > 0.08 else { return nil }
        let crop = CGRect(x:box.minX,y:1-box.maxY,width:box.width,height:box.height)
            .insetBy(dx:-0.006,dy:-0.006).intersection(CGRect(x:0,y:0,width:1,height:1))
        return crop.isEmpty || (crop.width >= 0.999 && crop.height >= 0.999) ? nil : crop
    }
    static func convert(_ r:CGRect,_ b:CGRect,_ rotation:Int) -> CGRect {
        let n:CGRect
        switch (rotation+360)%360 {
        case 90: n = CGRect(x:r.minY,y:r.minX,width:r.height,height:r.width)
        case 180: n = CGRect(x:1-r.maxX,y:r.minY,width:r.width,height:r.height)
        case 270: n = CGRect(x:1-r.maxY,y:1-r.maxX,width:r.height,height:r.width)
        default: n = CGRect(x:r.minX,y:1-r.maxY,width:r.width,height:r.height)
        }
        return CGRect(x:b.minX+n.minX*b.width,y:b.minY+n.minY*b.height,width:n.width*b.width,height:n.height*b.height).intersection(b)
    }
    private func drag(_ x:Int,_ y:Int,_ size:CGSize) -> some Gesture {
        DragGesture(minimumDistance:0,coordinateSpace:.global).onChanged { value in
            let old = start ?? frame
            start = old
            let dx = value.translation.width/max(1,size.width)
            let dy = value.translation.height/max(1,size.height)
            if x == 0 && y == 0 {
                frame = old.offsetBy(dx:min(1-old.maxX,max(-old.minX,dx)),dy:min(1-old.maxY,max(-old.minY,dy)))
                return
            }
            let left = x < 0 ? min(old.maxX-0.06,max(0,old.minX+dx)) : old.minX
            let right = x > 0 ? max(old.minX+0.06,min(1,old.maxX+dx)) : old.maxX
            let top = y < 0 ? min(old.maxY-0.06,max(0,old.minY+dy)) : old.minY
            let bottom = y > 0 ? max(old.minY+0.06,min(1,old.maxY+dy)) : old.maxY
            frame = CGRect(x:left,y:top,width:right-left,height:bottom-top)
        }.onEnded { _ in start = nil }
    }
    private func overlay(_ size:CGSize) -> some View {
        let w = size.width*frame.width, h = size.height*frame.height
        return ZStack {
            Rectangle().strokeBorder(Color.accentColor,lineWidth:2)
                .background(Color.clear).contentShape(Rectangle()).gesture(drag(0,0,size))
            ForEach(1...2,id:\.self) { i in
                Color.white.opacity(0.62).frame(width:1,height:h).offset(x:w*(CGFloat(i)/3-0.5)).allowsHitTesting(false)
                Color.white.opacity(0.62).frame(width:w,height:1).offset(y:h*(CGFloat(i)/3-0.5)).allowsHitTesting(false)
            }
            ForEach(0..<9,id:\.self) { i in
                let x = i%3-1, y = i/3-1
                if i != 4 {
                    Circle().fill(.white).overlay(Circle().stroke(Color.accentColor,lineWidth:2))
                        .frame(width:13,height:13).frame(width:26,height:26).contentShape(Rectangle())
                        .gesture(drag(x,y,size)).offset(x:CGFloat(x)*w/2,y:CGFloat(y)*h/2)
                }
            }
        }.frame(width:w,height:h).position(x:size.width*frame.midX,y:size.height*frame.midY)
    }
    var body:some View {
        VStack {
            GeometryReader { area in
                if let image {
                    let factor = min(area.size.width/max(1,image.size.width),area.size.height/max(1,image.size.height))
                    let size = CGSize(width:image.size.width*factor,height:image.size.height*factor)
                    ZStack {
                        Image(nsImage:image).resizable().brightness(-0.35)
                        Image(nsImage:image).resizable().mask {
                            Rectangle().frame(width:size.width*frame.width,height:size.height*frame.height)
                                .position(x:size.width*frame.midX,y:size.height*frame.midY)
                        }
                        overlay(size).disabled(finding)
                    }.frame(width:size.width,height:size.height).position(x:area.size.width/2,y:area.size.height/2)
                }
            }.padding(20)
            HStack {
                Text(missed ? "No edges found. Adjust manually." : "Drag the handles to resize.").foregroundStyle(.secondary)
                Spacer()
                Button(finding ? "Finding…" : "Find Edges",action:detect).disabled(finding || image == nil)
                Button("Reset") { missed = false; frame = CGRect(x:0,y:0,width:1,height:1) }
                Button("Apply Crop") {
                    let page = item.output()
                    commit(Self.convert(frame,page.bounds(for:.cropBox),page.rotation))
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.disabled(finding).padding(.horizontal,20)
        }.onAppear { image = item.output().thumbnail(of:NSSize(width:1500,height:1500),for:.cropBox) }
    }
}
