import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Pinned Apps: six slots of your favourite apps. Tap one to open it; the notch closes and
// shows "<App> Opened" with the app's icon popping in on the other side.

enum PinnedApps {
    static let slots = 6
}

extension NotchModel {
    func loadPinned() {
        let paths = UserDefaults.standard.stringArray(forKey: "pinnedApps") ?? []
        pinnedApps = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func savePinned() {
        UserDefaults.standard.set(pinnedApps.map(\.path), forKey: "pinnedApps")
    }

    func pin(_ url: URL) {
        guard url.pathExtension == "app", !pinnedApps.contains(url), pinnedApps.count < PinnedApps.slots else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { pinnedApps.append(url) }
        savePinned()
    }

    func unpin(_ url: URL) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { pinnedApps.removeAll { $0 == url } }
        savePinned()
    }

    /// Opens a file picker in /Applications to choose apps to pin.
    func choosePinned() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Pin"
        panel.message = "Choose up to \(PinnedApps.slots - pinnedApps.count) apps to pin to the notch"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] result in
            guard result == .OK, let self else { return }
            panel.urls.forEach { self.pin($0) }
        }
    }

    static func appName(_ url: URL) -> String {
        if let b = Bundle(url: url),
           let n = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") ?? b.object(forInfoDictionaryKey: "CFBundleName")) as? String,
           !n.isEmpty {
            return n
        }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    func launch(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        let name = Self.appName(url)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        // Keep the notch closed until the mouse moves off it, so it doesn't pop open again.
        holdClosed = true
        beginClose()
        show(LiveActivity(key: "launch", icon: "app.fill", title: name, detail: "Opened",
                          duration: 2.6, trailingImage: icon))
    }
}

struct AppsPage: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: TB.on ? PinnedApps.slots : 3), spacing: 8) {
            ForEach(0..<PinnedApps.slots, id: \.self) { i in
                if i < model.pinnedApps.count {
                    AppSlot(url: model.pinnedApps[i], model: model).popIn(i)
                } else {
                    EmptySlot { model.choosePinned() }.popIn(i)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AppSlot: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @StateObject private var hover = Flag()

    var body: some View {
        Button { model.launch(url) } label: {
            VStack(spacing: 4) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 36, height: 36)
                    .scaleEffect(hover.on ? 1.12 : 1)
                Text(NotchModel.appName(url)).font(.system(size: 10, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(hover.on ? 0.12 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hover.on {
                Button { model.unpin(url) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .padding(4)
                .help("Unpin")
            }
        }
        .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { hover.on = h } }
        .transition(.scale.combined(with: .opacity))
    }
}

struct EmptySlot: View {
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                Text("Add app").font(.system(size: 9))
            }
            .foregroundStyle(.white.opacity(hover.on ? 0.7 : 0.35))
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(.white.opacity(hover.on ? 0.4 : 0.18)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
    }
}

/// The app icon in the "Opened" pill: drops in spinning and bounces.
struct IconPop: View {
    let image: NSImage
    @StateObject private var shown = Flag()

    var body: some View {
        Image(nsImage: image).resizable()
            .frame(width: 22, height: 22)
            .scaleEffect(shown.on ? 1 : 0.2)
            .rotationEffect(.degrees(shown.on ? 0 : -160))
            .offset(x: shown.on ? 0 : -60)
            .opacity(shown.on ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.55).delay(Merge.duration * 0.6)) {
                    shown.on = true
                }
            }
    }
}
