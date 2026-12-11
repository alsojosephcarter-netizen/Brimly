import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

// Notch Player: your own videos and music, played right in the notch.
//
// Add files from the Media page. Notch keeps a copy in ~/Library/Application Support/Notch/Player,
// so they're still there if the originals move. Videos open at a comfortable size and can be made
// smaller or bigger. When the notch closes, what's playing becomes the music live activity, and a
// video keeps playing as its "album cover". Hovering the notch while it plays goes straight back to it.
//
// Anything macOS itself can play works: MP4, MOV, M4V, MP3, M4A, AAC, WAV, AIFF, CAF, FLAC and more.
// Formats macOS can't play (like MKV, WebM, AVI, OGG) are turned down with a message, not faked.

struct PlayerItem: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var file: String            // file name inside the Player folder
    var video: Bool
    var duration: Double
    var width: Double           // display size of the video (0 for audio)
    var height: Double
}

final class NotchPlayer: ObservableObject {
    static let shared = NotchPlayer()
    static let name = "Notch Player"

    @Published private(set) var library: [PlayerItem] = []
    @Published private(set) var current: PlayerItem? { willSet { model?.objectWillChange.send() } }
    @Published private(set) var playing = false
    // The notch's size depends on these, so it's told when they change (in the same animation).
    @Published var showLibrary = false { willSet { model?.objectWillChange.send() } }
    @Published var scale = 2 { willSet { model?.objectWillChange.send() } }   // index into `steps`
    @Published var volume: Double = 100 { didSet { player.volume = Float(volume / 100) } }
    @Published var message: String?             // e.g. "Couldn't add 2 files: macOS can't play MKV"
    @Published private(set) var artwork: NSImage?
    @Published private(set) var thumbs: [String: NSImage] = [:]

    let player = AVPlayer()
    weak var model: NotchModel?
    /// Lets the window make room before a bigger video appears (set by the app).
    var makeRoom: (() -> Void)?

    static let steps: [CGFloat] = [0.55, 0.75, 1.0, 1.3, 1.65, 2.0]
    static let baseWidth: CGFloat = 540
    static let border: CGFloat = 10
    static let controls: CGFloat = 52

    static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notch/Player", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    private var statusWatch: NSKeyValueObservation?
    private var endWatch: Any?

    var active: Bool { current != nil }
    var position: Double { let s = player.currentTime().seconds; return s.isFinite ? s : 0 }
    var hasVideo: Bool { current?.video == true }

    init() {
        if let data = UserDefaults.standard.data(forKey: "player.library"),
           let items = try? JSONDecoder().decode([PlayerItem].self, from: data) {
            library = items.filter { FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent($0.file).path) }
        }
        player.actionAtItemEnd = .pause
        statusWatch = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let now = p.timeControlStatus != .paused
                if self.playing != now { self.playing = now; self.model?.applyNotchPlayer() }
            }
        }
        endWatch = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil,
                                                          queue: .main) { [weak self] n in
            guard let self, (n.object as? AVPlayerItem) === self.player.currentItem else { return }
            self.next(wrap: false)
        }
        for item in library { makeThumb(item) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(library) { UserDefaults.standard.set(data, forKey: "player.library") }
    }

    func url(_ item: PlayerItem) -> URL { Self.folder.appendingPathComponent(item.file) }

    // MARK: Adding files

    /// Shows the file picker. The notch stays open while it's up.
    func chooseFiles() {
        model?.holdOpen = true
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.allowedContentTypes = [.audiovisualContent]
        p.message = "Choose videos or music to add to Notch Player"
        p.prompt = "Add"
        p.begin { [weak self] r in
            self?.model?.holdOpen = false
            if r == .OK { self?.add(p.urls) }
        }
    }

    /// Checks each file can be played, copies it into the Player folder and adds it to the library.
    func add(_ urls: [URL], then done: (() -> Void)? = nil) {
        Task {
            var added: [PlayerItem] = []
            var refused: [String] = []
            for u in urls {
                let asset = AVURLAsset(url: u)
                guard (try? await asset.load(.isPlayable)) == true else {
                    refused.append(u.pathExtension.isEmpty ? u.lastPathComponent : u.pathExtension.uppercased())
                    continue
                }
                let duration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
                var size = CGSize.zero
                if let track = try? await asset.loadTracks(withMediaType: .video).first,
                   let natural = try? await track.load(.naturalSize),
                   let transform = try? await track.load(.preferredTransform) {
                    let r = CGRect(origin: .zero, size: natural).applying(transform)
                    size = CGSize(width: abs(r.width), height: abs(r.height))
                }
                let id = UUID().uuidString
                let file = id + (u.pathExtension.isEmpty ? "" : "." + u.pathExtension.lowercased())
                do {
                    try FileManager.default.copyItem(at: u, to: Self.folder.appendingPathComponent(file))
                } catch {
                    refused.append(u.lastPathComponent)
                    continue
                }
                added.append(PlayerItem(id: id, name: u.deletingPathExtension().lastPathComponent, file: file,
                                        video: size.width > 0, duration: duration.isFinite ? duration : 0,
                                        width: size.width, height: size.height))
            }
            let added2 = added, refused2 = refused
            await MainActor.run {
                let added = added2, refused = refused2
                self.library.append(contentsOf: added)
                self.save()
                for item in added { self.makeThumb(item) }
                if refused.isEmpty {
                    self.message = nil
                } else {
                    let kinds = Array(Set(refused)).sorted().joined(separator: ", ")
                    self.message = "Couldn't add \(refused.count) file\(refused.count == 1 ? "" : "s"): macOS can't play \(kinds)."
                }
                done?()
            }
        }
    }

    func remove(_ item: PlayerItem) {
        if current?.id == item.id { stop() }
        try? FileManager.default.removeItem(at: url(item))
        library.removeAll { $0.id == item.id }
        thumbs[item.id] = nil
        save()
    }

    // MARK: Playing

    func play(_ item: PlayerItem) {
        // A bigger video needs a bigger window: grow it first, while nothing is moving.
        let wasVideo = hasVideo
        current = item
        if item.video && !wasVideo { scale = 2 }
        makeRoom?()
        player.replaceCurrentItem(with: AVPlayerItem(url: url(item)))
        player.volume = Float(volume / 100)
        player.play()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { showLibrary = false }
        artwork = thumbs[item.id]
        loadArtwork(item)
        model?.applyNotchPlayer()
    }

    func toggle() {
        guard let item = current else { return }
        if playing {
            player.pause()
        } else {
            // Finished: start again from the beginning.
            if item.duration > 0, position >= item.duration - 0.25 { player.seek(to: .zero) }
            player.play()
        }
    }

    func next(wrap: Bool = true) {
        guard let c = current, let i = library.firstIndex(of: c) else { return }
        if i + 1 < library.count { play(library[i + 1]) }
        else if wrap, let first = library.first { play(first) }
        else { player.pause(); model?.applyNotchPlayer() }
    }

    func previous() {
        guard let c = current, let i = library.firstIndex(of: c) else { return }
        // Like every music app: a few seconds in, "previous" restarts the song.
        if position > 3 || i == 0 { seek(to: 0) } else { play(library[i - 1]) }
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.model?.applyNotchPlayer() }
    }

    /// Stops and unloads, so the notch goes back to showing Music, Spotify or other apps.
    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = nil
        artwork = nil
        playing = false
        model?.applyNotchPlayer()
        model?.readMedia()
    }

    // MARK: Size

    /// How big the video is drawn at the chosen size, never bigger than the screen allows.
    func videoSize(step: Int? = nil) -> CGSize {
        let aspect: CGFloat = {
            guard let c = current, c.width > 0, c.height > 0 else { return 16 / 9 }
            return c.width / c.height
        }()
        let screen = NSScreen.screens.first?.frame.size ?? CGSize(width: 1440, height: 900)
        let bar = model?.barHeight ?? 32
        let maxW = screen.width - 80
        let maxH = screen.height * 0.86 - bar - Self.controls - Self.border
        var w = Self.baseWidth * Self.steps[min(max(step ?? scale, 0), Self.steps.count - 1)]
        if w > maxW { w = maxW }
        if w / aspect > maxH { w = maxH * aspect }
        return CGSize(width: w.rounded(), height: (w / aspect).rounded())
    }

    /// The largest the video can get (the window is made this big while it's open).
    var largestVideoSize: CGSize { videoSize(step: Self.steps.count - 1) }

    var canShrink: Bool { scale > 0 }
    var canGrow: Bool { scale < Self.steps.count - 1 && videoSize(step: scale + 1).width > videoSize().width + 1 }

    func resize(by d: Int) {
        let s = min(max(scale + d, 0), Self.steps.count - 1)
        guard s != scale else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) { scale = s }
    }

    // MARK: Pictures

    private func makeThumb(_ item: PlayerItem) {
        guard item.video else { return }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url(item)))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 320, height: 320)
        let at = CMTime(seconds: min(1, item.duration / 3), preferredTimescale: 600)
        gen.generateCGImageAsynchronously(for: at) { [weak self] cg, _, _ in
            guard let cg else { return }
            let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            DispatchQueue.main.async {
                self?.thumbs[item.id] = img
                if self?.current?.id == item.id { self?.artwork = img; self?.model?.applyNotchPlayer() }
            }
        }
    }

    /// Album art from a music file's tags (videos use a frame from the video).
    private func loadArtwork(_ item: PlayerItem) {
        guard !item.video else { return }
        Task {
            let asset = AVURLAsset(url: url(item))
            var img: NSImage?
            if let meta = try? await asset.load(.commonMetadata),
               let art = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first,
               let data = try? await art.load(.dataValue) {
                img = NSImage(data: data)
            }
            let found = img
            await MainActor.run {
                guard self.current?.id == item.id else { return }
                self.artwork = found
                self.model?.applyNotchPlayer()
            }
        }
    }
}

// MARK: - Video on screen

/// Shows Notch Player's video. Several of these can show the same video at once (the big one in
/// the notch and the little "cover" in the live activity).
struct PlayerVideo: NSViewRepresentable {
    var fill = false

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let l = AVPlayerLayer(player: NotchPlayer.shared.player)
        l.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        l.backgroundColor = NSColor.black.cgColor
        v.layer = l
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {}
}

/// The album cover, or, while Notch Player is showing a video, the video itself.
struct CoverView: View {
    @ObservedObject var model: NotchModel
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        if model.player == NotchPlayer.name && NotchPlayer.shared.hasVideo {
            PlayerVideo(fill: true)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            ArtworkView(image: model.artwork, size: size, radius: radius)
        }
    }
}

// MARK: - The page in the notch

struct PlayerPage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var np = NotchPlayer.shared

    var body: some View {
        VStack(spacing: 0) {
            // The menu-bar strip: back to Media, the library, and closing the player.
            HStack(spacing: 8) {
                Button { model.open(.media) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text(NotchPlayer.name).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.75))
                }
                .buttonStyle(.plain)
                Spacer()
                if np.current != nil {
                    StripButton(icon: np.showLibrary ? "play.rectangle.fill" : "list.bullet",
                                help: np.showLibrary ? "Now playing" : "Library") {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { np.showLibrary.toggle() }
                    }
                    StripButton(icon: "stop.fill", help: "Stop") { np.stop() }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: model.barHeight)

            if np.current == nil || np.showLibrary {
                PlayerLibrary(np: np)
                    .transition(.opacity)
            } else if np.hasVideo {
                VideoScreen(model: model, np: np)
                    .transition(.opacity)
            } else {
                AudioScreen(model: model, np: np)
                    .transition(.opacity)
            }
        }
    }
}

private struct StripButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 22, height: 20)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct VideoScreen: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var np: NotchPlayer

    var body: some View {
        let s = np.videoSize()
        VStack(spacing: 0) {
            PlayerVideo()
                .frame(width: s.width, height: s.height)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onTapGesture { np.toggle() }
            PlayerControls(model: model, np: np, sizeButtons: true)
                .frame(width: max(s.width, 360), height: NotchPlayer.controls)
                .padding(.bottom, NotchPlayer.border)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AudioScreen: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var np: NotchPlayer

    var body: some View {
        HStack(spacing: 16) {
            ArtworkView(image: np.artwork, size: 112, radius: 16)
                .shadow(color: model.artColor.opacity(0.6), radius: 14)
            VStack(alignment: .leading, spacing: 4) {
                Text(np.current?.name ?? "").font(.system(size: 15, weight: .bold)).lineLimit(1)
                Text(NotchPlayer.name).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                PlayerControls(model: model, np: np, sizeButtons: false)
                HStack(spacing: 6) {
                    Image(systemName: "speaker.fill").font(.system(size: 9))
                    Slider(value: $np.volume, in: 0...100).controlSize(.mini).tint(.white)
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 9))
                }
                .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PlayerControls: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var np: NotchPlayer
    let sizeButtons: Bool

    var body: some View {
        VStack(spacing: 4) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                SeekBar(position: np.position, duration: np.current?.duration ?? 0) { f in
                    np.seek(to: f * (np.current?.duration ?? 0))
                }
            }
            HStack(spacing: 14) {
                if sizeButtons {
                    ControlButton(icon: "minus.magnifyingglass") { np.resize(by: -1) }
                        .opacity(np.canShrink ? 1 : 0.3).disabled(!np.canShrink).help("Smaller")
                }
                Spacer(minLength: 0)
                ControlButton(icon: "backward.fill") { np.previous() }
                ControlButton(icon: np.playing ? "pause.fill" : "play.fill", size: 16, filled: true) { np.toggle() }
                ControlButton(icon: "forward.fill") { np.next() }
                Spacer(minLength: 0)
                if sizeButtons {
                    ControlButton(icon: "plus.magnifyingglass") { np.resize(by: 1) }
                        .opacity(np.canGrow ? 1 : 0.3).disabled(!np.canGrow).help("Bigger")
                }
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, sizeButtons ? 4 : 0)
    }
}

private struct PlayerLibrary: View {
    @ObservedObject var np: NotchPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your videos and music").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Button { np.chooseFiles() } label: {
                    Label("Add Files…", systemImage: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }
            if let m = np.message {
                Text(m).font(.system(size: 10)).foregroundStyle(.orange)
            }
            if np.library.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "play.rectangle.on.rectangle").font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("Add videos or music to play them in the notch")
                        .font(.system(size: 12, weight: .semibold))
                    Text("MP4, MOV, MP3, M4A, WAV, AIFF, FLAC and anything else your Mac can play")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(np.library) { item in
                            LibraryRow(np: np, item: item)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct LibraryRow: View {
    @ObservedObject var np: NotchPlayer
    let item: PlayerItem
    @StateObject private var hover = Flag()

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let t = np.thumbs[item.id] {
                    Image(nsImage: t).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(colors: item.video ? [.blue, .cyan] : [.purple, .pink],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: item.video ? "film" : "music.note")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .frame(width: 44, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(Self.time(item.duration) + (item.video ? " · Video" : " · Audio"))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            if np.current?.id == item.id {
                Image(systemName: np.playing ? "speaker.wave.2.fill" : "pause.fill")
                    .font(.system(size: 10)).foregroundStyle(.cyan)
            }
            if hover.on {
                Button { np.remove(item) } label: {
                    Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Remove from Notch Player")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(hover.on ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture { np.play(item) }
    }

    static func time(_ s: Double) -> String {
        let t = Int(s.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}
