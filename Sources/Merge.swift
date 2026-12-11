import SwiftUI

// Closing animation: the widgets and live popups shoot back into the notch and melt into it.
//
// How it works:
// • Each widget/popup shrinks into a small rounded blob (its frame shrinks, the corners stay
//   round, nothing gets stretched) while flying to the middle of the notch. Its text blurs
//   and fades straight away; the black shape fades a little later.
// • Underneath, a "goo" Canvas draws plain black copies of every shape, blurs them, then cuts
//   the blur off at 50% opacity. Shapes that get close blend into one blob, like clay.
// • Each flying shape has two "ghost" copies in the goo on slightly slower springs. Mid-flight
//   they spread out along the path and melt together into a streak: the motion blur.
// • The notch itself shrinks on its own spring with no overshoot, so it doesn't wobble.

enum Merge {
    /// How long the close takes, including the slowest ghost settling.
    static let duration: Double = 0.58
    /// Widgets and popups: soft, slightly squishy (the "clay" feel).
    static let spring = Animation.spring(response: 0.4, dampingFraction: 0.8)
    /// The notch: smooth, no bounce.
    static let notchSpring = Animation.spring(response: 0.37, dampingFraction: 1.0)
    /// Ghost copies trail behind on slower springs.
    static func ghost(_ k: Int) -> Animation {
        .spring(response: 0.4 + 0.06 * Double(k), dampingFraction: 0.8)
    }
    static let ghosts = 3
    /// Size of the blob each thing becomes as it reaches the notch.
    static let widgetBlob = CGSize(width: 46, height: 26)
    static let cardBlob = CGSize(width: 70, height: 24)
}

extension NotchModel {
    func beginClose() {
        guard expanded, !closing else { return }
        // The camera turns off once the notch has closed: stopping it at the start swapped out the
        // camera view right as the animation began, and the Mirror's close stalled.
        let wasMirror = page == .mirror
        // Leaving with the Mirror open keeps the camera on, shown as a live activity.
        let keepMirror = wasMirror && !camera.denied
        if keepMirror { mirrorLive = true }
        if !wasMirror { camera.stop() }
        let calm = Prefs.shared.reduceMotion
        withAnimation(calm ? .easeOut(duration: 0.18) : Merge.spring) { closing = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + (calm ? 0.2 : Merge.duration)) {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                self.expanded = false
                self.closing = false
                self.page = .home
                self.homePage = 0
            }
            if wasMirror && !keepMirror { self.camera.stop() }
            // Mirror left open: its big view is now off screen, so unplug it (see detachPreview).
            if keepMirror && self.mirrorLive { self.camera.detachPreview() }
        }
    }
}

/// A black rounded shape with content that, on close, shrinks into a blob and flies by (dx, dy).
/// Its layout size never changes, so nothing around it jumps.
struct MergeBlob<Content: View>: View {
    let closing: Bool
    let size: CGSize
    let radius: CGFloat
    let end: CGSize
    let dx: CGFloat
    let dy: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        let calm = Prefs.shared.reduceMotion
        let shrink = closing && !calm
        let sz = shrink ? end : size
        let r = shrink ? end.height / 2 : radius
        let dx = calm ? 0 : self.dx
        let dy = calm ? 0 : self.dy
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        ZStack {
            ThemeFill(shape: shape)
            content()
                .frame(width: size.width, height: size.height)
                .blur(radius: closing ? 14 : 0)
                .opacity(closing ? 0 : 1)
                .animation(.easeIn(duration: 0.14), value: closing)
        }
        .frame(width: sz.width, height: sz.height)
        .clipShape(shape)
        .frame(width: size.width, height: size.height)
        .offset(x: closing ? dx : 0, y: closing ? dy : 0)
        .animation(Merge.spring, value: closing)
        // The real shape hands over to the goo copy underneath partway through.
        .opacity(closing ? 0 : 1)
        .animation(.easeIn(duration: Merge.duration * 0.5), value: closing)
    }
}

struct GooLayer: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        GeometryReader { geo in
            let goo = Canvas { ctx, size in
                ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
                ctx.addFilter(.blur(radius: 10))
                ctx.drawLayer { layer in
                    if let s = ctx.resolveSymbol(id: 0) {
                        layer.draw(s, at: CGPoint(x: size.width / 2, y: size.height / 2))
                    }
                }
            } symbols: {
                GooShapes(model: model)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .tag(0)
            }
            if Prefs.shared.theme == .solid {
                goo
            } else {
                // Glass themes: the clay shapes cut a hole in a sheet of glass, so the merge is glass too.
                ThemeFill(shape: Rectangle()).mask(goo)
            }
        }
        .opacity(model.closing && !Prefs.shared.reduceMotion ? 1 : 0)
        .animation(.easeOut(duration: 0.1), value: model.closing)
        .allowsHitTesting(false)
    }
}

/// Plain black copies of everything, in the same places as the real views, plus ghosts.
struct GooShapes: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let closing = model.closing
        let es = model.expandedSize
        let cs = model.collapsedSize
        let side = model.widgetSide
        let sideX = es.width / 2 + WidgetSize.gap + side / 2
        let items = model.liveItems.count

        ZStack(alignment: .top) {
            // Notch (extended above the screen edge so the blur can't eat its flat top)
            if Prefs.shared.island {
                RoundedRectangle(cornerRadius: min((closing ? cs.height : es.height) / 2, 30), style: .continuous)
                    .frame(width: closing ? cs.width : es.width, height: closing ? cs.height : es.height)
                    .animation(Merge.notchSpring, value: closing)
            } else {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .frame(width: closing ? cs.width : es.width, height: (closing ? cs.height : es.height) + 40)
                    .offset(y: -40)
                    .animation(Merge.notchSpring, value: closing)
            }

            if model.showsWidgets {
                ForEach([-1.0, 1.0].filter { ($0 < 0 ? Prefs.shared.leftWidget : Prefs.shared.rightWidget) != .none },
                        id: \.self) { dir in
                    ForEach(0..<Merge.ghosts, id: \.self) { k in
                        blob(closing: closing, size: CGSize(width: side, height: side), radius: 24,
                             end: Merge.widgetBlob,
                             from: CGPoint(x: dir * sideX, y: model.barHeight + WidgetSize.gap),
                             to: CGPoint(x: dir * (cs.width / 2 - 20), y: cs.height / 2 - side / 2))
                            .animation(Merge.ghost(k), value: closing)
                    }
                }
            }

            ForEach(0..<items, id: \.self) { i in
                ForEach(0..<Merge.ghosts, id: \.self) { k in
                    blob(closing: closing, size: CGSize(width: es.width, height: LiveCardSize.height), radius: 18,
                         end: Merge.cardBlob,
                         from: CGPoint(x: 0, y: es.height + LiveCardSize.gap
                                       + CGFloat(i) * (LiveCardSize.height + LiveCardSize.gap)),
                         to: CGPoint(x: 0, y: cs.height / 2 - LiveCardSize.height / 2))
                        .animation(Merge.ghost(k), value: closing)
                }
            }
        }
        .foregroundStyle(Color.black)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// `from`/`to` are the top-centre of the shape's (fixed) layout box.
    func blob(closing: Bool, size: CGSize, radius: CGFloat, end: CGSize, from: CGPoint, to: CGPoint) -> some View {
        let sz = closing ? end : size
        return RoundedRectangle(cornerRadius: closing ? end.height / 2 : radius, style: .continuous)
            .frame(width: sz.width, height: sz.height)
            .frame(width: size.width, height: size.height)
            .offset(x: closing ? to.x : from.x, y: closing ? to.y : from.y)
    }
}
