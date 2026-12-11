import SwiftUI

// Small reusable animations. All of them calm down to simple fades with Reduce motion on.

/// Pops a view in: grows from a little smaller, rises a few points and un-blurs. `index`
/// staggers a row of them so they arrive one after another.
struct PopIn: ViewModifier {
    let index: Int
    var after: Double = 0.06
    @StateObject private var shown = Flag()

    func body(content: Content) -> some View {
        let calm = Prefs.shared.reduceMotion
        let on = shown.on || calm
        content
            .scaleEffect(on ? 1 : 0.8)
            .offset(y: on ? 0 : 8)
            .blur(radius: on ? 0 : 4)
            .opacity(shown.on ? 1 : 0)
            .onAppear {
                withAnimation(calm ? .easeOut(duration: 0.15)
                                   : .spring(response: 0.42, dampingFraction: 0.68)
                                        .delay(after + Double(index) * 0.045)) {
                    shown.on = true
                }
            }
    }
}

extension View {
    func popIn(_ index: Int = 0, after: Double = 0.06) -> some View {
        modifier(PopIn(index: index, after: after))
    }

    /// Digits roll to their new value instead of just swapping.
    func rolling<V: Equatable>(_ value: V) -> some View {
        contentTransition(.numericText())
            .animation(Prefs.shared.reduceMotion ? nil : .snappy(duration: 0.35), value: value)
    }
}

/// Slides pages sideways like an iPhone: forward pushes in from the right, back from the left.
extension AnyTransition {
    static func push(forward: Bool) -> AnyTransition {
        if Prefs.shared.reduceMotion { return .opacity }
        let inEdge: Edge = forward ? .trailing : .leading
        let outEdge: Edge = forward ? .leading : .trailing
        return .asymmetric(insertion: .move(edge: inEdge).combined(with: .opacity),
                           removal: .move(edge: outEdge).combined(with: .opacity))
    }
}

/// Circle that grows from the middle, used to "open" the Mirror like a camera iris.
struct IrisMask: View {
    let open: Bool

    var body: some View {
        GeometryReader { g in
            let d = hypot(g.size.width, g.size.height)
            Circle()
                .frame(width: d, height: d)
                .scaleEffect(open ? 1 : 0.02)
                .position(x: g.size.width / 2, y: g.size.height / 2)
                .animation(Prefs.shared.reduceMotion ? .easeOut(duration: 0.2)
                                                     : .spring(response: 0.6, dampingFraction: 0.8), value: open)
        }
    }
}
