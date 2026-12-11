import SwiftUI
import AppKit

// Notch pet: a little black blob that lives in the notch. Every so often it climbs out and wanders
// along the menu bar, looks around, hops, dances when music is playing, and walks back home into
// the notch. When you step away from your Mac it falls asleep wherever it is.
//
// It's drawn in its own see-through window under the notch (so it disappears behind the notch
// when it goes home) and every click goes straight through it.

final class PetBrain: ObservableObject {
    enum Mode { case home, walking, idle, hopping, sleeping }

    // Published once per frame as one value, so SwiftUI redraws the little guy once.
    struct Frame: Equatable {
        var x: CGFloat = 0          // from the middle of the screen
        var facing: CGFloat = 1     // 1 = right, -1 = left
        var step: Double = 0        // walk cycle
        var hop: CGFloat = 0        // height off the ground
        var squash: CGFloat = 0     // -1 … 1
        var blink = false
        var asleep = false
        var dancing = false
        var look: CGFloat = 0       // eyes glancing, -1 … 1
        var time: Double = 0
    }

    @Published var f = Frame()
    var mode: Mode = .home
    var halfWidth: CGFloat = 700       // how far it can go from the middle
    var notchHalf: CGFloat = 95        // the notch's half width: inside that, it's home

    private var target: CGFloat = 0
    private var until = Date().addingTimeInterval(4)
    private var nextBlink = Date().addingTimeInterval(3)
    private var hopStart = Date.distantPast
    private var last = Date()

    func tick(idleSeconds: Double, musicPlaying: Bool) {
        let now = Date()
        let dt = min(0.1, now.timeIntervalSince(last))
        last = now
        var n = f
        n.time += dt

        // Falls asleep when you're away; wakes up with a little hop.
        if idleSeconds > 90 && mode != .home && mode != .sleeping { mode = .sleeping }
        if mode == .sleeping && idleSeconds < 2 { mode = .hopping; hopStart = now; until = now.addingTimeInterval(1.5) }
        n.asleep = mode == .sleeping

        switch mode {
        case .home:
            n.hop = 0
            if now > until && idleSeconds < 60 {
                // Climb out one side or the other and head somewhere.
                n.facing = Bool.random() ? 1 : -1
                n.x = 0
                pickTarget(from: 0, side: n.facing)
                mode = .walking
            }
        case .walking:
            let speed: CGFloat = 46
            let dir: CGFloat = target > n.x ? 1 : -1
            n.facing = dir
            n.x += dir * speed * CGFloat(dt)
            n.step += dt * 9
            n.hop = abs(sin(CGFloat(n.step))) * 1.6
            if (dir > 0 && n.x >= target) || (dir < 0 && n.x <= target) {
                n.x = target
                n.hop = 0
                if target == 0 {
                    mode = .home
                    until = now.addingTimeInterval(.random(in: 25...70))
                } else {
                    mode = .idle
                    until = now.addingTimeInterval(.random(in: 3...8))
                }
            }
        case .idle:
            n.dancing = musicPlaying
            if musicPlaying {
                // Bob to the beat (roughly).
                n.hop = abs(sin(CGFloat(n.time) * 2 * .pi * 1.05)) * 3
                n.squash = sin(CGFloat(n.time) * 2 * .pi * 2.1) * 0.25
            } else {
                n.hop = 0
                n.squash = sin(CGFloat(n.time) * 1.6) * 0.06      // breathing
                n.look = sin(CGFloat(n.time) * 0.7) > 0.6 ? 1 : sin(CGFloat(n.time) * 0.7) < -0.6 ? -1 : 0
            }
            if now > until {
                n.dancing = false
                n.look = 0
                let roll = Double.random(in: 0...1)
                if roll < 0.25 {
                    mode = .hopping; hopStart = now; until = now.addingTimeInterval(0.8)
                } else if roll < 0.6 {
                    pickTarget(from: n.x, side: Bool.random() ? 1 : -1)
                    mode = .walking
                } else {
                    target = 0                       // home time
                    mode = .walking
                }
            }
        case .hopping:
            let t = now.timeIntervalSince(hopStart)
            let p = min(1, t / 0.55)
            n.hop = CGFloat(sin(p * .pi)) * 7
            n.squash = p < 0.12 ? 0.35 : p > 0.92 ? 0.3 : -0.15
            if now > until {
                n.hop = 0; n.squash = 0
                mode = .idle
                until = now.addingTimeInterval(.random(in: 2...5))
            }
        case .sleeping:
            n.hop = 0
            n.squash = sin(CGFloat(n.time) * 0.9) * 0.1     // slow sleepy breaths
        }
        if mode != .idle { n.dancing = false }

        // Blinks
        if now > nextBlink {
            n.blink = true
            if now > nextBlink.addingTimeInterval(0.12) {
                n.blink = false
                nextBlink = now.addingTimeInterval(.random(in: 2.5...6))
            }
        }
        if n != f { f = n }
    }

    private func pickTarget(from x: CGFloat, side: CGFloat) {
        let lo = notchHalf + 30, hi = max(lo + 40, halfWidth - 30)
        var t = CGFloat.random(in: lo...hi) * side
        if abs(t - x) < 60 { t = -t }
        target = t
    }

    /// Bring it home right now (used when it's turned off or the Mac locks).
    func reset() {
        mode = .home
        until = Date().addingTimeInterval(4)
        f = Frame()
    }
}

final class Pet {
    static let shared = Pet()
    weak var model: NotchModel?
    let brain = PetBrain()
    private var panel: NSPanel?
    private var sprite: PetSprite?
    private var holeHalf: CGFloat = 95
    private var maskedHalf: CGFloat = -1
    private var maskedWidth: CGFloat = -1
    private var timer: Timer?
    private static let testing = ProcessInfo.processInfo.environment["NOTCH_PET_TEST"] != nil

    static let size = CGSize(width: 22, height: 17)
    static let roof: CGFloat = 24        // room above the ground for hops and Zzz

    /// Shows or hides the pet to match Settings (and hides it while the Mac is locked).
    func sync() {
        let want = Prefs.shared.notchPet && !LockScreen.shared.isLocked
        if want { show() } else { hide() }
    }

    private func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            // Above the notch's window (mainMenu + 3): a window under it gets hidden wherever that
            // window reaches, even where it's see-through. A notch-shaped hole in this window
            // (see `draw`) makes walking home still look like disappearing into the notch.
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            // Walking and hopping just slide the pet across the window (cheap for Core Animation);
            // its 60×41 point picture is redrawn only when how it looks changes.
            let root = NSView()
            root.wantsLayer = true
            let sprite = PetSprite(frame: NSRect(x: 0, y: 0, width: 60, height: Pet.size.height + Pet.roof))
            root.addSubview(sprite)
            p.contentView = root
            self.sprite = sprite
            panel = p
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                   object: nil, queue: .main) { [weak self] _ in self?.place() }
        }
        place()
        panel?.orderFrontRegardless()
        guard timer == nil else { return }
        schedule(1.0 / 60)
    }

    /// 60 times a second while it's out and moving; much less while it's hidden in the notch,
    /// asleep, or nobody can see the screen.
    private func schedule(_ interval: Double) {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        rate = interval
    }
    private var rate = 0.0

    private func wantedRate() -> Double {
        if !ScreenState.awake { return 2 }
        switch brain.mode {
        case .home: return 0.5          // hidden behind the notch, just waiting for its next walk
        case .sleeping: return 1.0 / 30  // slow breaths and drifting z's
        default: return 1.0 / 60
        }
    }

    /// Puts the pet where the brain says, and updates its picture only if it looks different.
    private func draw() {
        guard let sprite, let root = sprite.superview else { return }
        let f = brain.f
        var l = f
        l.x = 0
        l.hop = f.hop > 0.2 ? 1 : 0          // the picture only cares whether it's off the ground
        if !l.asleep && !l.dancing { l.time = 0 }   // time only animates the z's and music notes
        if sprite.look != l { sprite.look = l }
        let origin = NSPoint(x: (root.bounds.width / 2 + f.x - 30).rounded(.toNearestOrAwayFromZero),
                             y: f.hop + 1)
        if holeHalf != maskedHalf || root.bounds.width != maskedWidth {
            maskedHalf = holeHalf
            maskedWidth = root.bounds.width
            let b = root.bounds
            let hole = CGRect(x: b.midX - holeHalf, y: -20, width: holeHalf * 2, height: b.height + 40)
            let path = CGMutablePath()
            path.addRect(b.insetBy(dx: 0, dy: -60))
            path.addRoundedRect(in: hole, cornerWidth: 10, cornerHeight: 10)
            let mask = (root.layer?.mask as? CAShapeLayer) ?? CAShapeLayer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.fillRule = .evenOdd
            mask.path = path
            mask.frame = b
            root.layer?.mask = mask
            CATransaction.commit()
        }
        if sprite.frame.origin != origin {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sprite.setFrameOrigin(origin)
            CATransaction.commit()
        }
    }

    private func hide() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil)
        brain.reset()
    }

    private func place() {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let f = screen.frame
        let bar = max(22, f.maxY - screen.visibleFrame.maxY)
        // A strip along the top: its bottom edge is the bottom of the menu bar (the pet's floor).
        let h = bar
        panel.setFrame(NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h), display: true)
        brain.halfWidth = f.width / 2
    }

    private func tick() {
        guard let m = model else { return }
        brain.notchHalf = m.collapsedSize.width / 2
        // The hole follows whatever the notch is showing (wider when open or showing an activity).
        holeHalf = (m.expanded || m.closing ? m.expandedSize.width : m.collapsedSize.width) / 2
        var idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if Self.testing { idle = 0 }      // self-test: act as if someone's using the Mac
        brain.tick(idleSeconds: idle, musicPlaying: m.isPlaying && m.player != nil)
        draw()
        let want = wantedRate()
        if want != rate { schedule(want) }
    }
}

/// The pet's picture, drawn with Core Graphics. (SwiftUI's renderer makes the main thread wait
/// for the window server on every redraw, which at 60 frames a second held up the whole app.)
final class PetSprite: NSView {
    var look = PetBrain.Frame() { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }       // top-left origin, like the old SwiftUI drawing

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let f = look
        let s = Pet.size
        let W = bounds.width, H = bounds.height
        // Body, squashed and flipped around the middle of its feet.
        ctx.saveGState()
        ctx.translateBy(x: W / 2, y: H)
        ctx.scaleBy(x: (1 + f.squash * 0.18) * f.facing, y: 1 - f.squash * 0.2)
        ctx.translateBy(x: -s.width / 2, y: -s.height)
        Self.drawBody(ctx, f, s.width, s.height)
        ctx.restoreGState()

        let shadow = NSShadow()
        shadow.shadowColor = .black
        shadow.shadowBlurRadius = 1
        shadow.shadowOffset = .zero
        let top = H - s.height - 2              // just above its head

        if f.asleep {
            for i in 0..<3 {
                let p = (f.time * 0.5 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                let font = NSFont.systemFont(ofSize: 6 + CGFloat(p) * 4, weight: .heavy)
                let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: font.pointSize) } ?? font
                let alpha = p < 0.8 ? 1 : (1 - p) * 5
                let str = NSAttributedString(string: "z", attributes: [
                    .font: rounded, .foregroundColor: NSColor.white.withAlphaComponent(alpha), .shadow: shadow])
                let size = str.size()
                let cx = W / 2 + 12 * f.facing + CGFloat(p) * 7
                let cy = top - size.height / 2 - CGFloat(p) * 12
                str.draw(at: NSPoint(x: cx - size.width / 2, y: cy - size.height / 2))
            }
        }
        if f.dancing, let note = Self.note {
            let size = note.size
            let cx = W / 2 - 14 * f.facing
            let cy = top - size.height / 2 - CGFloat(sin(f.time * 3)) * 3
            NSGraphicsContext.saveGraphicsState()
            shadow.set()
            note.draw(in: NSRect(x: cx - size.width / 2, y: cy - size.height / 2, width: size.width, height: size.height),
                      from: .zero, operation: .sourceOver, fraction: 0.85, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private static let note: NSImage? = {
        let cfg = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)
            .applying(.init(paletteColors: [.white]))
        return NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }()

    /// The blob: black like the notch, with a thin light outline so it shows on any menu bar.
    private static func drawBody(_ ctx: CGContext, _ f: PetBrain.Frame, _ w: CGFloat, _ h: CGFloat) {
        let black = NSColor.black.cgColor
        // Feet: two little nubs that step while walking.
        let stride = f.hop > 0.2 && !f.asleep ? CGFloat(sin(f.step)) * 2.5 : 0
        for (i, fx) in [w * 0.32, w * 0.68].enumerated() {
            let lift = i == 0 ? max(0, stride) : max(0, -stride)
            let foot = CGRect(x: fx - 2.5 + (i == 0 ? stride : -stride) * 0.4, y: h - 3.5 - lift, width: 5, height: 3.5)
            let path = CGPath(roundedRect: foot, cornerWidth: 1.75, cornerHeight: 1.75, transform: nil)
            ctx.addPath(path); ctx.setFillColor(black); ctx.fillPath()
            ctx.addPath(path); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(0.8); ctx.strokePath()
        }
        // Body: a soft mochi shape, flatter on the bottom.
        let b = CGRect(x: 0.5, y: 0.5, width: w - 1, height: h - 3)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: b.minX + 3, y: b.maxY))
        p.addLine(to: CGPoint(x: b.maxX - 3, y: b.maxY))
        p.addQuadCurve(to: CGPoint(x: b.maxX, y: b.maxY - 4), control: CGPoint(x: b.maxX, y: b.maxY))
        p.addCurve(to: CGPoint(x: b.midX, y: b.minY),
                   control1: CGPoint(x: b.maxX, y: b.minY + 3), control2: CGPoint(x: b.maxX - 3, y: b.minY))
        p.addCurve(to: CGPoint(x: b.minX, y: b.maxY - 4),
                   control1: CGPoint(x: b.minX + 3, y: b.minY), control2: CGPoint(x: b.minX, y: b.minY + 3))
        p.addQuadCurve(to: CGPoint(x: b.minX + 3, y: b.maxY), control: CGPoint(x: b.minX, y: b.maxY))
        p.closeSubpath()
        ctx.addPath(p); ctx.setFillColor(black); ctx.fillPath()
        ctx.addPath(p); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(1); ctx.strokePath()

        // Eyes (drawn facing right; the whole picture flips to face left).
        let ey = b.minY + b.height * 0.45
        let look = f.look * 1.2
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setStrokeColor(NSColor.white.cgColor)
        for ex in [w * 0.52, w * 0.76] {
            let cx = ex + look
            if f.asleep || f.blink {
                ctx.move(to: CGPoint(x: cx - 2, y: ey))
                ctx.addQuadCurve(to: CGPoint(x: cx + 2, y: ey), control: CGPoint(x: cx, y: ey + (f.asleep ? 1.6 : 0.6)))
                ctx.setLineWidth(1.1); ctx.setLineCap(.round); ctx.strokePath()
            } else {
                ctx.fillEllipse(in: CGRect(x: cx - 1.6, y: ey - 2.2, width: 3.2, height: 4.4))
            }
        }
        // A little blush when dancing.
        if f.dancing {
            ctx.setFillColor(NSColor.systemPink.withAlphaComponent(0.8).cgColor)
            ctx.fillEllipse(in: CGRect(x: w * 0.82, y: ey + 2.2, width: 3, height: 1.6))
        }
    }
}
