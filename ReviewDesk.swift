import SwiftUI
import PDFKit

struct Review: NSViewRepresentable {
    let sheet:Sheet
    func makeNSView(context:Context) -> PDFView {
        let view = PDFView()
        let doc = PDFDocument()
        doc.insert(sheet.output(),at:0)
        view.displayMode = .singlePage
        view.displaysPageBreaks = true
        view.pageBreakMargins = NSEdgeInsets(top:14,left:14,bottom:14,right:14)
        view.document = doc
        view.displayBox = .cropBox
        view.backgroundColor = .clear
        view.autoScales = true
        DispatchQueue.main.async { view.autoScales = true; view.layoutDocumentView() }
        return view
    }
    func updateNSView(_ view:PDFView,context:Context) {}
}

struct PageThumbnail:View, Equatable {
    let item:Sheet
    static func == (lhs:Self,rhs:Self) -> Bool {
        lhs.item.id == rhs.item.id && lhs.item.angle == rhs.item.angle && lhs.item.crop == rhs.item.crop
    }
    var body:some View {
        Image(nsImage:item.output().thumbnail(of:NSSize(width:108,height:132),for:.cropBox))
            .resizable().scaledToFit().frame(width:54,height:66).shadow(radius:1)
            .accessibilityHidden(true)
    }
}

struct ReviewDesk:View {
    @ObservedObject var model:Studio
    @State private var cropping = false
    let item:Sheet
    let position:Int
    var body:some View {
        VStack(spacing:0) {
            if cropping {
                
                CropView(item:item) { rect in
                    model.crop(item.id,to:rect)
                    cropping = false
                }
            } else {
                Review(sheet:item).id("\(item.id)-\(item.angle)-\(String(describing:item.crop))")
            }
            HStack(spacing:8) {
                if cropping {
                    Button("Cancel Crop") { cropping = false }.keyboardShortcut(.cancelAction)
                } else {
                    Button { cropping = true } label: { Label("Crop",systemImage:"crop") }
                    if item.crop != nil {
                        Button { model.crop(item.id,to:nil) } label: { Image(systemName:"crop.rotate") }
                            .help("Reset crop").accessibilityLabel("Reset crop")
                    }
                    Button { model.rotate(-90) } label: { Image(systemName:"rotate.left") }
                        .help("Rotate left").accessibilityLabel("Rotate left")
                    Button { model.rotate(90) } label: { Image(systemName:"rotate.right") }
                        .help("Rotate right").accessibilityLabel("Rotate right")
                    Divider().frame(height:18)
                    Button { model.removePage() } label: { Image(systemName:"trash") }
                        .help("Remove page").accessibilityLabel("Remove page")
                }
                Spacer()
                ViewThatFits(in:.horizontal) {
                    Text("Page \(position+1) of \(model.pages.count)").fixedSize()
                    Text("\(position+1)/\(model.pages.count)").fixedSize()
                }.monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if !cropping {
                    ViewThatFits(in:.horizontal) {
                        Button("Scan Another Page",systemImage:"scanner") { model.scanning = true }.fixedSize()
                        Button { model.scanning = true } label: { Image(systemName:"scanner") }
                            .help("Scan another page").accessibilityLabel("Scan another page")
                    }
                    Button("Save PDF…",action:model.save).buttonStyle(.borderedProminent).keyboardShortcut("s")
                }
            }.controlSize(.regular).padding(14).glassPanel(20).padding(12)
        }
        .onChange(of:item.id) { _,_ in cropping = false }
        .onChange(of:item.angle) { _,_ in cropping = false }
        .onChange(of:item.crop) { _,_ in cropping = false }
    }
}
