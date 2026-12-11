import SwiftUI
import AppKit

// Themes: what the notch, widgets and popups are made of.
// • Solid: black (the original look)
// • Liquid Glass: Apple's Liquid Glass (macOS 26+), clear and glossy, no black
// • Frosted: frosted glass blur of what's behind the notch

enum NotchTheme: String, CaseIterable {
    case solid = "Solid", liquid = "Liquid Glass", frosted = "Frosted"

    var caption: String {
        switch self {
        case .solid: return "Classic black"
        case .liquid: return "Clear, glossy glass"
        case .frosted: return "Soft blurred glass"
        }
    }
}

/// Fills a shape with the current theme. Used everywhere the notch used to be plain black.
struct ThemeFill<S: Shape>: View {
    let shape: S
    var theme: NotchTheme = Prefs.shared.theme

    var body: some View {
        switch theme {
        case .solid:
            shape.fill(Color.black)
        case .liquid:
            if #available(macOS 26, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                Frosted(material: .hudWindow).clipShape(shape)
            }
        case .frosted:
            Frosted(material: .hudWindow)
                .clipShape(shape)
                .overlay(shape.fill(Color.black.opacity(0.12)))
                .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        }
    }
}

/// macOS's own blur of whatever is behind the window.
struct Frosted: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

// MARK: - Settings picker

struct ThemePicker: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        HStack(spacing: 12) {
            ForEach(NotchTheme.allCases, id: \.self) { t in
                let on = prefs.theme == t
                Button { prefs.theme = t } label: {
                    VStack(spacing: 8) {
                        ZStack {
                            // A bit of colour behind each preview so the glass has something to show
                            LinearGradient(colors: [.purple, .blue, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
                            Circle().fill(Color.orange).frame(width: 30).offset(x: -26, y: 8)
                            ThemeFill(shape: UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14,
                                                                    style: .continuous),
                                      theme: t)
                                .frame(width: 96, height: 34)
                                .overlay(
                                    HStack(spacing: 4) {
                                        Image(systemName: "music.note").font(.system(size: 9))
                                        Spacer()
                                        Capsule().fill(.white.opacity(0.8)).frame(width: 18, height: 4)
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                )
                                .frame(maxHeight: .infinity, alignment: .top)
                        }
                        .frame(width: 140, height: 70)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(on ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: on ? 2.5 : 1))

                        VStack(spacing: 1) {
                            Text(t.rawValue).font(.system(size: 12, weight: .semibold))
                            Text(t.caption).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}
