import SwiftUI
import AppKit

// Colour picker: pick any colour on screen with macOS's own magnifier, and its code is copied.

enum ColorFormat: String, CaseIterable { case hex = "Hex", rgb = "RGB", hsl = "HSL" }

final class ColorPicker: ObservableObject {
    static let shared = ColorPicker()
    weak var model: NotchModel?

    /// Recent colours as "#RRGGBB", newest first.
    @Published private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "colors.recent") ?? []
    @Published var format = ColorFormat(rawValue: UserDefaults.standard.string(forKey: "colors.format") ?? "") ?? .hex {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: "colors.format") }
    }
    private var sampler: NSColorSampler?

    /// Closes the notch so it's not in the way, then shows the magnifier.
    func pick() {
        model?.beginClose()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let s = NSColorSampler()
            self.sampler = s
            s.show { [weak self] c in
                guard let self else { return }
                self.sampler = nil
                guard let c, let hex = Self.hex(c) else { return }      // Esc: nothing picked
                self.remember(hex)
                self.copy(hex, announce: true)
            }
        }
    }

    func remember(_ hex: String) {
        var r = recent.filter { $0 != hex }
        r.insert(hex, at: 0)
        recent = Array(r.prefix(12))
        UserDefaults.standard.set(recent, forKey: "colors.recent")
    }

    func clear() {
        recent = []
        UserDefaults.standard.removeObject(forKey: "colors.recent")
    }

    func copy(_ hex: String, announce: Bool = false) {
        let text = Self.text(hex, format)
        model?.copy(.text(text))
        guard announce, let m = model else { return }
        m.show(LiveActivity(key: "color-picked", icon: "circle.fill", color: Self.color(hex),
                            title: "Copied \(text)", detail: "", duration: 2.5))
    }

    // MARK: Conversions

    static func hex(_ c: NSColor) -> String? {
        guard let s = c.usingColorSpace(.sRGB) else { return nil }
        func b(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(s.redComponent), b(s.greenComponent), b(s.blueComponent))
    }

    static func rgb(_ hex: String) -> (Int, Int, Int) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        return ((v >> 16) & 255, (v >> 8) & 255, v & 255)
    }

    static func color(_ hex: String) -> Color {
        let (r, g, b) = rgb(hex)
        return Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }

    static func text(_ hex: String, _ f: ColorFormat) -> String {
        let (r, g, b) = rgb(hex)
        switch f {
        case .hex: return hex
        case .rgb: return "rgb(\(r), \(g), \(b))"
        case .hsl:
            let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
            let mx = max(rf, gf, bf), mn = min(rf, gf, bf), l = (mx + mn) / 2, d = mx - mn
            var h = 0.0, s = 0.0
            if d > 0 {
                s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
                switch mx {
                case rf: h = (gf - bf) / d + (gf < bf ? 6 : 0)
                case gf: h = (bf - rf) / d + 2
                default: h = (rf - gf) / d + 4
                }
                h *= 60
            }
            return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        }
    }
}

struct ColorsPage: View {
    @ObservedObject var picker = ColorPicker.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { picker.pick() } label: {
                    Label("Pick a colour", systemImage: "eyedropper.halffull")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(Capsule().fill(LinearGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .purple],
                                                                  startPoint: .leading, endPoint: .trailing).opacity(0.85)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                Spacer()
                Picker("", selection: $picker.format) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .controlSize(.small)
            }
            if picker.recent.isEmpty {
                Text("Click anywhere on screen to pick its colour. The code is copied for you.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("Recent · click to copy").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                    Spacer()
                    Button("Clear") { picker.clear() }.buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: TB.on ? 12 : 6), spacing: 8) {
                    ForEach(picker.recent, id: \.self) { hex in Swatch(hex: hex) }
                }
            }
        }
    }
}

private struct Swatch: View {
    let hex: String
    @ObservedObject var picker = ColorPicker.shared
    @StateObject private var hover = Flag()
    @StateObject private var copied = Flag()

    var body: some View {
        Button {
            picker.copy(hex)
            copied.on = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { copied.on = false }
        } label: {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ColorPicker.color(hex))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.15)))
                    .overlay { if copied.on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).shadow(radius: 2) } }
                    .frame(height: 30)
                    .scaleEffect(hover.on ? 1.06 : 1)
                Text(hex).font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { hover.on = h } }
        .help(ColorPicker.text(hex, picker.format))
    }
}
