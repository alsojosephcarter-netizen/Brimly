import SwiftUI
import AppKit

// Internet speed test, using the one built into macOS (/usr/bin/networkQuality). It measures
// against Apple's servers. Run through a pretend terminal so it reports live readings as it goes.

struct SpeedResult: Codable, Hashable, Identifiable {
    var id: Date { date }
    let date: Date
    let down: Double         // Mbps
    let up: Double           // Mbps
    let latency: Double?     // ms, when idle
    let quality: String?     // "High", "Medium", "Low": how well it copes when busy
}

final class SpeedTest: ObservableObject {
    static let shared = SpeedTest()
    weak var model: NotchModel?

    enum State: Equatable { case idle, running, done, failed(String) }
    @Published private(set) var state: State = .idle
    @Published private(set) var down: Double = 0
    @Published private(set) var up: Double = 0
    @Published private(set) var history: [SpeedResult] = []

    private var proc: Process?
    private var buffer = ""
    private var latency: Double?
    private var quality: String?
    private var finalDown: Double?
    private var finalUp: Double?

    private init() {
        if let d = UserDefaults.standard.data(forKey: "speed.history"),
           let h = try? JSONDecoder().decode([SpeedResult].self, from: d) { history = h }
    }

    var last: SpeedResult? { history.first }
    var running: Bool { state == .running }

    func toggle() { running ? stop() : start() }

    func start() {
        guard !running else { return }
        down = 0; up = 0; buffer = ""; latency = nil; quality = nil; finalDown = nil; finalUp = nil
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        p.arguments = ["-q", "/dev/null", "/usr/bin/networkQuality", "-M", "20"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.read(s) }
        }
        p.terminationHandler = { [weak self] p in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { self?.finished(code: p.terminationStatus) }
        }
        do {
            try p.run()
            proc = p
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { state = .running }
            showLive()
        } catch {
            state = .failed("Couldn't start the speed test")
        }
    }

    func stop() {
        guard let p = proc else { return }
        proc = nil
        p.terminationHandler = nil
        p.terminate()
        withAnimation { state = .idle }
        model?.dismiss(key: "speed-run")
    }

    // MARK: Reading the output

    private func read(_ chunk: String) {
        buffer += chunk
        if buffer.count > 20_000 { buffer = String(buffer.suffix(8_000)) }
        // Live lines look like: "Downlink: 46.931 Mbps, 0 RPM - Uplink: 72.703 Mbps, 0 RPM"
        let lines = buffer.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
        for line in lines.suffix(6) {
            if let v = Self.mbps(in: line, after: "Downlink:") { down = v }
            if let v = Self.mbps(in: line, after: "Uplink:") { up = v }
        }
        for line in lines {
            if let v = Self.mbps(in: line, after: "Downlink capacity:") { finalDown = v }
            if let v = Self.mbps(in: line, after: "Uplink capacity:") { finalUp = v }
            if line.contains("Idle Latency:"), let r = line.range(of: #"[0-9.]+(?= milliseconds)"#, options: .regularExpression) {
                latency = Double(line[r])
            }
            if line.hasPrefix("Responsiveness:") {
                quality = line.dropFirst("Responsiveness:".count).trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: " ").first
            }
        }
        if running { showLive() }
    }

    /// "Downlink: 46.931 Mbps" → 46.931, converting kbps and Gbps.
    static func mbps(in line: String, after label: String) -> Double? {
        guard let r = line.range(of: label) else { return nil }
        let rest = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        guard let m = rest.range(of: #"^[0-9.]+ [kKMG]bps"#, options: .regularExpression) else { return nil }
        let parts = rest[m].split(separator: " ")
        guard let n = Double(parts[0]) else { return nil }
        switch parts[1].first {
        case "k", "K": return n / 1000
        case "G": return n * 1000
        default: return n
        }
    }

    private func finished(code: Int32) {
        guard proc != nil else { return }      // stopped by hand
        proc = nil
        model?.dismiss(key: "speed-run")
        guard let d = finalDown, let u = finalUp else {
            withAnimation { state = .failed(code == 0 ? "No result. Are you online?" : "Couldn't reach the test servers. Are you online?") }
            model?.show(LiveActivity(key: "speed-done", icon: "wifi.exclamationmark", color: .orange,
                                     title: "Speed test failed", detail: "Check you're online", duration: 3))
            return
        }
        down = d; up = u
        let r = SpeedResult(date: Date(), down: d, up: u, latency: latency, quality: quality)
        history = Array(([r] + history).prefix(8))
        if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: "speed.history") }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { state = .done }
        // Shown when you're not looking at the speed test page.
        if let m = model, !(m.expanded && m.page == .speed) {
            m.show(LiveActivity(key: "speed-done", style: .banner, icon: "speedometer", color: .green,
                                title: "↓ \(Self.nice(d))  ↑ \(Self.nice(u)) Mbps",
                                detail: "Speed test", body: latency.map { "Latency \(Int($0.rounded())) ms" + (quality.map { " · \($0) responsiveness" } ?? "") } ?? "",
                                duration: 6, tap: { [weak m] in m?.open(.speed) }))
        }
    }

    private func showLive() {
        guard let m = model else { return }
        // On the page itself the dials show it, so no card underneath too.
        if m.expanded && m.page == .speed { m.dismiss(key: "speed-run"); return }
        m.show(LiveActivity(key: "speed-run", icon: "speedometer", color: .green,
                            title: "Speed test", detail: "↓ \(Self.nice(down))  ↑ \(Self.nice(up)) Mbps",
                            sticky: true, tap: { [weak m] in m?.open(.speed) }))
    }

    static func nice(_ v: Double) -> String {
        v >= 100 ? String(Int(v.rounded())) : v >= 10 ? String(format: "%.1f", v) : String(format: "%.2f", v)
    }
}

// MARK: - Page

struct SpeedPage: View {
    @ObservedObject var speed = SpeedTest.shared

    var body: some View {
        let layout = TB.on ? AnyLayout(HStackLayout(alignment: .center, spacing: 30)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            HStack(spacing: 14) {
                Dial(label: "Download", icon: "arrow.down", value: speed.running || speed.state == .done ? speed.down : speed.last?.down ?? 0,
                     color: .green, live: speed.running)
                Dial(label: "Upload", icon: "arrow.up", value: speed.running || speed.state == .done ? speed.up : speed.last?.up ?? 0,
                     color: .cyan, live: speed.running)
                VStack(alignment: .leading, spacing: 8) {
                    Button { speed.toggle() } label: {
                        Label(speed.running ? "Stop" : speed.history.isEmpty ? "Start test" : "Test again",
                              systemImage: speed.running ? "stop.fill" : "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(speed.running ? Color.white.opacity(0.15) : Color.green.opacity(0.8)))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    status
                }
                .frame(width: 150, alignment: .leading)
            }
            if !speed.history.isEmpty { history }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder var status: some View {
        switch speed.state {
        case .running:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Measuring… about 20 s").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
            }
        case .failed(let why):
            Text(why).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(2)
        default:
            if let r = speed.last {
                VStack(alignment: .leading, spacing: 2) {
                    if let l = r.latency { Text("Latency \(Int(l.rounded())) ms").font(.system(size: 10, weight: .semibold)) }
                    if let q = r.quality { Text("\(q) responsiveness").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)) }
                    Text(r.date, style: .relative).font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
                        + Text(" ago").font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
                }
            } else {
                Text("Uses the speed test built into macOS, against Apple's servers. Uses about 100–300 MB.")
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45)).lineLimit(3)
            }
        }
    }

    var history: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Recent").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
            ForEach(speed.history.prefix(TB.on ? 4 : 3)) { r in
                HStack(spacing: 10) {
                    Text(r.date, format: .dateTime.day().month(.abbreviated).hour().minute())
                        .frame(width: 112, alignment: .leading).foregroundStyle(.white.opacity(0.5))
                    Text("↓ \(SpeedTest.nice(r.down))").foregroundStyle(.green)
                    Text("↑ \(SpeedTest.nice(r.up))").foregroundStyle(.cyan)
                    Text("Mbps").foregroundStyle(.white.opacity(0.4))
                    if let l = r.latency { Text("\(Int(l.rounded())) ms").foregroundStyle(.white.opacity(0.6)) }
                }
                .font(.system(size: 10, weight: .medium)).monospacedDigit()
            }
        }
        .frame(maxWidth: TB.on ? 330 : .infinity, alignment: .leading)
    }
}

/// A round gauge: fills along a log scale from 1 to 1000 Mbps.
private struct Dial: View {
    let label: String
    let icon: String
    let value: Double
    let color: Color
    let live: Bool

    var body: some View {
        let frac = value <= 0 ? 0 : min(1, max(0.02, log10(max(value, 1)) / 3))
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * frac).stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(135))
                .shadow(color: color.opacity(live ? 0.7 : 0.3), radius: live ? 6 : 3)
                .animation(.spring(response: 0.6, dampingFraction: 0.8), value: frac)
            VStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: 9, weight: .bold)).foregroundStyle(color)
                Text(value > 0 ? SpeedTest.nice(value) : "–").font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit().contentTransition(.numericText()).animation(.default, value: value)
                Text("Mbps").font(.system(size: 8)).foregroundStyle(.white.opacity(0.5))
                Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: 96, height: 96)
    }
}
