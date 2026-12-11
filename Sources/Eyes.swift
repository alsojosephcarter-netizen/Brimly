import SwiftUI
import AppKit

// Notch eyes (turn on in Settings): two little eyes in the resting notch that follow your
// cursor, blink now and then, and fall asleep when you stop using the Mac.

struct NotchEyes: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        // 30fps while you're around; 8fps once they've nodded off (just the drifting z's).
        TimelineView(AdaptiveSchedule {
            let idle = min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved),
                           CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown))
            return idle > 45 ? 1.0 / 8 : 1.0 / 60
        }) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let idle = min(
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved),
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown))
            let asleep = idle > 45
            let open = asleep ? 0.08 : blink(t)
            HStack(spacing: 12) {
                Eye(open: open, look: look(side: -1))
                Eye(open: open, look: look(side: 1))
            }
            .overlay(alignment: .topTrailing) {
                if asleep {
                    // little z's drifting up
                    let p = t.truncatingRemainder(dividingBy: 2) / 2
                    Text("z").font(.system(size: 8 + p * 3, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(1 - p))
                        .offset(x: 10 + p * 6, y: -2 - p * 8)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: asleep)
        }
    }

    /// 1 = open, 0 = shut. A quick blink roughly every 4 seconds, sometimes a double blink.
    func blink(_ t: Double) -> CGFloat {
        let cycle = 4.3
        let k = floor(t / cycle)
        let phase = t - k * cycle
        let double = Int(k) % 3 == 0
        func shut(_ at: Double) -> CGFloat {
            let d = abs(phase - at)
            return d < 0.07 ? CGFloat(d / 0.07) : 1
        }
        return min(shut(0.07), double ? shut(0.32) : 1)
    }

    /// How far (in points) the pupil leans toward the cursor.
    func look(side: CGFloat) -> CGSize {
        guard let screen = NSScreen.screens.first else { return .zero }
        let drop: CGFloat = Prefs.shared.drop
        let eye = CGPoint(x: screen.frame.midX + side * 8, y: screen.frame.maxY - drop - model.barHeight / 2)
        let m = NSEvent.mouseLocation
        let dx = m.x - eye.x, dy = m.y - eye.y
        let dist = max(1, hypot(dx, dy))
        let reach = min(dist / 160, 1) * 2.6
        return CGSize(width: dx / dist * reach, height: -dy / dist * reach)
    }
}

struct Eye: View {
    let open: CGFloat
    let look: CGSize

    var body: some View {
        ZStack {
            Capsule().fill(Color.white)
            Circle().fill(Color.black).frame(width: 5.5, height: 5.5).offset(look)
        }
        .frame(width: 10, height: 13)
        .scaleEffect(x: 1, y: max(0.08, open), anchor: .center)
        .clipShape(Capsule())
    }
}
