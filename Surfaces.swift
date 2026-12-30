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

// Copy-on-write snapshots share the immutable PDF pages. Keep only recent edits.
struct EditHistory<Value> {
    private var past = [Value]()
    private var future = [Value]()
    var canUndo:Bool { !past.isEmpty }
    var canRedo:Bool { !future.isEmpty }

    mutating func record(_ value:Value) {
        if past.count >= 30 { past.removeFirst() }
        past.append(value)
        future.removeAll()
    }
    mutating func undo(_ current:Value) -> Value? {
        guard let value = past.popLast() else { return nil }
        future.append(current)
        return value
    }
    mutating func redo(_ current:Value) -> Value? {
        guard let value = future.popLast() else { return nil }
        past.append(current)
        return value
    }
}
