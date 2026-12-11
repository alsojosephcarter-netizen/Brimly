import SwiftUI
import AppKit

// Locking and unlocking. While the Mac is locked the notch is hidden and can't be opened. When you
// unlock, it flies in from above the screen, bounces into place and shows an unlock popup: the
// padlock springs open, with "Welcome back" for Touch ID or "Unlocked" for a password.
//
// How it knows:
//  • locked / unlocked: macOS's com.apple.screenIsLocked / screenIsUnlocked notifications
//  • Touch ID: the Touch ID service logs "MATCH" / "NO-MATCH"; Notch reads those lines with
//    `log stream`, only while the Mac is locked

final class LockScreen {
    static let shared = LockScreen()
    weak var model: NotchModel?
    weak var notchPanel: NSPanel?

    private(set) var isLocked = false
    private var logProcess: Process?
    private var lastMatch: Date?
    private var lastFail = Date.distantPast
    private var fails = 0
    private var partial = ""

    func start(model: NotchModel, notchPanel: NSPanel) {
        self.model = model
        self.notchPanel = notchPanel
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.lock() }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.unlock() }
    }

    // MARK: Events

    func lock() {
        guard !isLocked else { return }
        isLocked = true
        fails = 0
        lastMatch = nil
        log("locked")
        startTouchIDWatch()
        Pet.shared.sync()
        // Close the notch, pull it up into the top of the screen, then hide it: nothing can be
        // opened or seen until you unlock.
        guard let m = model else { notchPanel?.orderOut(nil); return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            m.expanded = false
            m.closing = false
            m.page = .home
            m.homePage = 0
        }
        let calm = !Prefs.shared.isOn(.lock) || Prefs.shared.reduceMotion
        if calm {
            withTransaction(t) { m.entrance = 0 }
            notchPanel?.orderOut(nil)
            return
        }
        withAnimation(.timingCurve(0.5, 0, 0.9, 0.4, duration: 0.26)) { m.entrance = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            guard let self, self.isLocked else { return }
            self.notchPanel?.orderOut(nil)
        }
    }

    func touchIDFailed() {
        guard isLocked, Date().timeIntervalSince(lastFail) > 0.6 else { return }   // one finger can log several lines
        lastFail = Date()
        fails += 1
        log("touch id no match")
    }

    func touchIDMatched() {
        log("touch id match")
        lastMatch = Date()
    }

    func unlock() {
        guard isLocked else { return }
        isLocked = false
        // The Touch ID line can arrive a moment after the unlock, so wait a beat before deciding.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let touchID = self.lastMatch.map { Date().timeIntervalSince($0) < 6 } ?? false
            self.stopTouchIDWatch()
            self.log(touchID ? "unlocked with touch id" : "unlocked")
            self.flyIn(touchID: touchID, fails: self.fails)
            Pet.shared.sync()
        }
    }

    private func flyIn(touchID: Bool, fails: Int) {
        guard let m = model else { notchPanel?.orderFrontRegardless(); return }
        guard Prefs.shared.isOn(.lock), !Prefs.shared.reduceMotion else {
            m.entrance = 1
            notchPanel?.orderFrontRegardless()
            return
        }
        let tries = fails == 0 ? "" : " · \(fails + (touchID ? 1 : 0)) tries"
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            m.entrance = 0
            m.show(LiveActivity(key: "lock-unlock", icon: "lock.open.fill", color: .green,
                                title: touchID ? "Welcome back" : "Unlocked",
                                detail: (touchID ? "Touch ID" : "Password") + tries, duration: 2.6))
        }
        notchPanel?.orderFrontRegardless()
        // Grow down out of the top edge, stretch a touch past full size, and settle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.68)) { m.entrance = 1 }
        }
        // A little wobble as it lands.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { m.gulpNow() }
        log("flew in")
    }

    private func log(_ s: String) {
        if ["NOTCH_LOCK_TEST", "NOTCH_LOG"].contains(where: { ProcessInfo.processInfo.environment[$0] != nil }) {
            NSLog("LOCK TEST %@", s)
        }
    }

    // MARK: Touch ID results (only while locked)

    private func startTouchIDWatch() {
        guard logProcess == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--style", "compact",
                       "--predicate", "process == \"biometrickitd\" AND eventMessage CONTAINS \"matchResult\""]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.read(s) }
        }
        do {
            try p.run()
            logProcess = p
        } catch {
            NSLog("Notch: couldn't watch Touch ID: %@", "\(error)")
        }
    }

    private func read(_ chunk: String) {
        partial += chunk
        while let nl = partial.firstIndex(of: "\n") {
            let line = String(partial[..<nl])
            partial = String(partial[partial.index(after: nl)...])
            guard line.contains("matchResult") else { continue }
            if line.contains("NO-MATCH") { touchIDFailed() }
            else if line.contains("MATCH") { touchIDMatched() }
        }
    }

    private func stopTouchIDWatch() {
        logProcess?.terminate()
        logProcess = nil
        partial = ""
    }

    /// For testing the parser and animations without locking the Mac.
    func simulate(_ line: String) { read(line + "\n") }
}

/// The unlock popup: the padlock starts shut, then springs open in green.
struct UnlockPill: View {
    let a: LiveActivity
    let height: CGFloat
    @StateObject private var open = Flag()

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: open.on ? "lock.open.fill" : "lock.fill")
                .foregroundStyle(open.on ? Color.green : .white)
                .contentTransition(.symbolEffect(.replace.downUp))
                .symbolEffect(.bounce, value: open.on)
                .scaleEffect(open.on ? 1.12 : 1)
                .frame(width: 20)
            Text(a.title).lineLimit(1)
                .opacity(open.on ? 1 : 0)
                .offset(x: open.on ? 0 : -8)
            Spacer(minLength: 8)
            if a.detail.hasPrefix("Touch ID") {
                Image(systemName: "touchid").foregroundStyle(.green)
                    .symbolEffect(.variableColor.iterative.reversing, options: .nonRepeating, value: open.on)
            } else {
                Image(systemName: "key.fill").foregroundStyle(.green)
            }
            Text(a.detail).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: height)
        .onAppear {
            // Let the notch land first, then the padlock pops open.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.55)) { open.on = true }
            }
        }
    }
}
