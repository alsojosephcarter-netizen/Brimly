import SwiftUI
import AppKit

enum TimerMode: String, CaseIterable { case timer = "Timer", stopwatch = "Stopwatch", pomodoro = "Pomodoro" }

/// The timer's alarm: rings again and again until it's stopped (or after 10 minutes, if you're away).
enum TimerAlarm {
    private static var timer: Timer?
    private static var started = Date()
    static var ringing: Bool { timer != nil }

    static func start() {
        stop()
        started = Date()
        ring()
        timer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { _ in
            if Date().timeIntervalSince(started) > 600 { stop(); return }
            ring()
        }
    }

    static func stop() {
        timer?.invalidate()
        timer = nil
    }

    private static func ring() {
        // A fresh copy each time, so rings never cut each other off.
        (NSSound(named: "Glass")?.copy() as? NSSound)?.play()
    }
}

extension NotchModel {
    func startCountdown(_ seconds: Double, phase: String? = nil) {
        TimerAlarm.stop()
        countdownTotal = seconds
        countdownEnd = Date().addingTimeInterval(seconds)
        countdownPaused = nil
        pomodoroPhase = phase
    }

    func pauseCountdown() {
        guard let e = countdownEnd else { return }
        countdownPaused = max(0, e.timeIntervalSinceNow)
        countdownEnd = nil
    }

    func resumeCountdown() {
        guard let p = countdownPaused else { return }
        countdownEnd = Date().addingTimeInterval(p)
        countdownPaused = nil
    }

    func cancelCountdown() {
        countdownEnd = nil
        countdownPaused = nil
        pomodoroPhase = nil
    }

    func addMinute() {
        if let e = countdownEnd { countdownEnd = e.addingTimeInterval(60) }
        if let p = countdownPaused { countdownPaused = p + 60 }
        countdownTotal += 60
    }

    func remaining(at d: Date) -> Double? {
        if let e = countdownEnd { return max(0, e.timeIntervalSince(d)) }
        return countdownPaused
    }

    func toggleStopwatch() {
        if let s = stopwatchStart {
            stopwatchAccum += Date().timeIntervalSince(s)
            stopwatchStart = nil
        } else {
            stopwatchStart = Date()
        }
    }

    func resetStopwatch() {
        stopwatchStart = nil
        stopwatchAccum = 0
    }

    func stopwatchTime(at d: Date) -> Double {
        stopwatchAccum + (stopwatchStart.map { d.timeIntervalSince($0) } ?? 0)
    }

    /// Text for the resting pill.
    func timerText(at d: Date) -> String? {
        if let r = remaining(at: d) { return Self.clock(r) }
        if stopwatchStart != nil { return Self.clock(stopwatchTime(at: d)) }
        return nil
    }

    static func clock(_ s: Double, tenths: Bool = false) -> String {
        let t = Int(s.rounded(tenths ? .down : .up))
        var out = t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                            : String(format: "%d:%02d", t / 60, t % 60)
        if tenths { out += String(format: ".%d", Int((s - Double(Int(s))) * 10)) }
        return out
    }

    /// Called every second.
    func checkTimers() {
        guard let e = countdownEnd, e <= Date() else { return }
        countdownEnd = nil
        if let phase = pomodoroPhase {
            // Pomodoro carries straight on into the next part, so it rings just once.
            NSSound(named: "Glass")?.play()
            let next = phase == "Focus" ? "Break" : "Focus"
            show(LiveActivity(key: "timer-done", style: .banner, icon: "timer", color: .orange,
                              title: phase == "Focus" ? "Focus done. Take a break" : "Break's over. Back to it",
                              detail: "Pomodoro", body: next == "Break" ? "5 minute break started" : "25 minute focus started",
                              duration: 8))
            startCountdown(next == "Focus" ? 25 * 60 : 5 * 60, phase: next)
        } else {
            // Keeps ringing, and stays up, until it's stopped.
            let total = countdownTotal
            TimerAlarm.start()
            show(LiveActivity(key: "timer-done", style: .banner, icon: "timer", color: .orange,
                              title: "Time's up!", detail: "Timer", body: Self.clock(total) + " timer finished",
                              buttons: [ActivityButton(icon: "stop.fill", color: .white.opacity(0.18)) {
                                            TimerAlarm.stop()
                                        },
                                        ActivityButton(icon: "arrow.clockwise", color: .orange) { [weak self] in
                                            self?.startCountdown(total)
                                        }],
                              sticky: true))
        }
    }
}

struct TimerPage: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let layout = TB.on ? AnyLayout(HStackLayout(spacing: 48)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            HStack(spacing: 6) {
                ForEach(TimerMode.allCases, id: \.self) { m in
                    Button { model.timerMode = m } label: {
                        Text(m.rawValue).font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .foregroundStyle(model.timerMode == m ? .black : .white)
                            .background(Capsule().fill(model.timerMode == m ? Color.orange : Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                }
            }

            TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                VStack(spacing: 0) {
                    if model.timerMode == .pomodoro, let phase = model.pomodoroPhase {
                        Text(phase.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1)
                            .foregroundStyle(phase == "Focus" ? .orange : .green)
                    }
                    Text(bigText(ctx.date))
                        .font(.system(size: TB.on ? 46 : 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .rolling(model.timerMode == .stopwatch ? "" : bigText(ctx.date))
                }
            }

            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func bigText(_ d: Date) -> String {
        switch model.timerMode {
        case .stopwatch: return NotchModel.clock(model.stopwatchTime(at: d), tenths: true)
        case .timer:
            guard model.pomodoroPhase == nil, let r = model.remaining(at: d) else { return "0:00" }
            return NotchModel.clock(r)
        case .pomodoro:
            guard model.pomodoroPhase != nil, let r = model.remaining(at: d) else { return "25:00" }
            return NotchModel.clock(r)
        }
    }

    @ViewBuilder var controls: some View {
        let countdownActive = model.countdownEnd != nil || model.countdownPaused != nil
        switch model.timerMode {
        case .timer:
            if countdownActive && model.pomodoroPhase == nil {
                HStack(spacing: 14) {
                    RoundButton(icon: "xmark", color: .white.opacity(0.15)) { model.cancelCountdown() }
                    RoundButton(icon: model.countdownEnd != nil ? "pause.fill" : "play.fill", color: .orange) {
                        model.countdownEnd != nil ? model.pauseCountdown() : model.resumeCountdown()
                    }
                    RoundButton(icon: "plus", label: "1m", color: .white.opacity(0.15)) { model.addMinute() }
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(Array([1, 3, 5, 10, 15, 30, 60].enumerated()), id: \.element) { i, m in
                        Button { model.startCountdown(Double(m) * 60) } label: {
                            Text(m == 60 ? "1h" : "\(m)m").font(.system(size: 11, weight: .semibold))
                                .frame(width: 36, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                        .popIn(i)
                    }
                }
            }
        case .stopwatch:
            HStack(spacing: 14) {
                RoundButton(icon: "arrow.counterclockwise", color: .white.opacity(0.15)) { model.resetStopwatch() }
                RoundButton(icon: model.stopwatchStart != nil ? "pause.fill" : "play.fill", color: .orange) {
                    model.toggleStopwatch()
                }
            }
        case .pomodoro:
            if model.pomodoroPhase != nil {
                HStack(spacing: 14) {
                    RoundButton(icon: "stop.fill", color: .white.opacity(0.15)) { model.cancelCountdown() }
                    RoundButton(icon: model.countdownEnd != nil ? "pause.fill" : "play.fill", color: .orange) {
                        model.countdownEnd != nil ? model.pauseCountdown() : model.resumeCountdown()
                    }
                    RoundButton(icon: "forward.end.fill", color: .white.opacity(0.15)) {
                        model.countdownEnd = Date()   // skip to the next phase
                        model.countdownPaused = nil
                        model.checkTimers()
                    }
                }
            } else {
                Button { model.startCountdown(25 * 60, phase: "Focus") } label: {
                    Label("Start 25 min focus", systemImage: "play.fill").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(Color.orange))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct RoundButton: View {
    let icon: String
    var label: String? = nil
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                if let label { Text(label).font(.system(size: 10, weight: .bold)) }
            }
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(Circle().fill(color))
        }
        .buttonStyle(.plain)
    }
}
