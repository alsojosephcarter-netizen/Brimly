import Foundation
import AppKit
import SwiftUI

// Performance probe (NOTCH_PERF=1). A background thread pings the main thread every 8ms and
// times how long it takes to answer. Anything over 16ms means the notch missed a frame.
// Every 10 seconds it logs: the longest stall, how many frames were missed, and main-thread
// timer wakeups, so changes can be compared before and after.

enum Perf {
    private static var maxStall: Double = 0
    private static var missed = 0
    private static var pings = 0
    private static let lock = NSLock()
    static var bodies = 0             // times the whole notch view was rebuilt

    static func start() {
        guard let mode = ProcessInfo.processInfo.environment["NOTCH_PERF"] else { return }
        let verbose = mode == "2"     // also log every single stall, with its time
        let t = Thread {
            while true {
                let sent = CFAbsoluteTimeGetCurrent()
                let sem = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { sem.signal() }
                sem.wait()
                let ms = (CFAbsoluteTimeGetCurrent() - sent) * 1000
                lock.lock()
                pings += 1
                maxStall = max(maxStall, ms)
                if ms > 16.7 { missed += Int(ms / 16.7) }
                lock.unlock()
                if ms > 16.7 && verbose { NSLog("PERF stall %.1fms", ms) }
                Thread.sleep(forTimeInterval: 0.008)
            }
        }
        t.qualityOfService = .userInteractive
        t.start()
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            lock.lock()
            let line = String(format: "PERF maxStall=%.1fms missedFrames=%d pings=%d notchRebuilds=%d",
                              maxStall, missed, pings, bodies)
            maxStall = 0; missed = 0; pings = 0; bodies = 0
            lock.unlock()
            NSLog("%@", line)
        }
    }
}

/// Whether anyone can see the screen. When the display sleeps (or the Mac locks), every
/// animation in Notch drops to almost nothing.
enum ScreenState {
    static var awake = true
    static func start() {
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in awake = false }
        c.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in awake = true }
        c.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in awake = false }
        c.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in awake = true }
    }
}

/// A TimelineView schedule whose speed can change as it goes: each next frame asks how long
/// to wait. Used so animations run fast while they matter and slow down (or nearly stop) when
/// nobody's looking.
struct AdaptiveSchedule: TimelineSchedule {
    let interval: () -> Double

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(at: startDate, interval: interval, lowFrequency: mode == .lowFrequency)
    }

    struct Entries: Sequence, IteratorProtocol {
        var at: Date
        let interval: () -> Double
        let lowFrequency: Bool
        mutating func next() -> Date? {
            let d = at
            let gap = ScreenState.awake ? interval() : 2
            at = d.addingTimeInterval(lowFrequency ? Swift.max(1, gap) : gap)
            return d
        }
    }
}
