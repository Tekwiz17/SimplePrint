import SwiftUI

private struct Surface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let radius:CGFloat
    @ViewBuilder func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        if opaque {
            content.background(Color(nsColor:.controlBackgroundColor),in:shape)
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular,in:shape)
        } else {
            content.background(.regularMaterial,in:shape)
        }
    }
}
extension View {
    func glassPanel(_ radius:CGFloat = 24) -> some View { modifier(Surface(radius:radius)) }
}
