import SwiftUI
import VaultCore
#if os(iOS)
import MediaPlayer
import AVFAudio
#endif

/// The colours of the covers seen in this run.
@MainActor private enum ArtworkColorCache {
    static var colors: [String: [Color]] = [:]
    static var tones: [String: Color] = [:]
}

/// The backdrop of «Сейчас играет»: a colour field from the artwork's
/// dominant colours, darkened just enough for white text. `calm` (the music
/// player, Apple Music): one tone, darker towards the bottom. With Reduce
/// Transparency, or before the colours are known, it is the plain dark stage.
struct ArtworkBackdrop: View {
    var cover: String?
    var calm = false
    /// The calm backdrop under the queue: deeper.
    var deep = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.apiClient) private var api
    @State private var loaded: [Color] = []
    @State private var loadedTone: Color?
    /// The colours already read for this cover show from the first frame (a
    /// player sliding in is not black until they load).
    private var colors: [Color] { loaded.isEmpty ? ArtworkColorCache.colors[cover ?? ""] ?? [] : loaded }
    private var tone: Color? { loadedTone ?? ArtworkColorCache.tones[cover ?? ""] }

    /// Reads a cover's colours ahead of the page that will show them (the mini player).
    static func prime(_ cover: String?, api: APIClient?) async {
        guard let cover, ArtworkColorCache.colors[cover] == nil, let api,
              // the colours come from a 24-pixel thumbnail: the smallest server step is plenty
              let url = imageURL(server: await api.resolver.ready(), ref: cover, width: ArtworkColors.sampleWidth),
              let (data, _) = try? await api.data(from: url) else { return }
        let colors = await ArtworkColors.dominant(data)
        guard !colors.isEmpty else { return }
        ArtworkColorCache.tones[cover] = await ArtworkColors.tone(data)?.color
        ArtworkColorCache.colors[cover] = colors
    }

    var body: some View {
        ZStack {
            Tokens.Colors.stage
            if reduceTransparency {
                EmptyView()
            } else if calm {
                if let tone {
                    Rectangle().fill(tone)
                    LinearGradient(stops: deep ? Tokens.Colors.queueWash : Tokens.Colors.playerWash, startPoint: .top, endPoint: .bottom)
                        .id(deep)
                        .transition(.opacity)
                    if deep {
                        LinearGradient(colors: [Tokens.Colors.queueShade, .clear], startPoint: .leading, endPoint: .trailing)
                    }
                }
            } else if let first = colors.first {
                let rest = colors.dropFirst()
                LinearGradient(colors: [first, rest.first ?? first], startPoint: .top, endPoint: .bottom)
                ForEach(Array(rest.enumerated()), id: \.offset) { i, c in
                    RadialGradient(colors: [c.opacity(0.85), .clear], center: Self.centers[i % Self.centers.count],
                                   startRadius: 0, endRadius: 520)
                }
                LinearGradient(colors: [Tokens.Colors.scrimLight, Tokens.Colors.scrim], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
        .motion(.easeInOut(duration: Tokens.Duration.artwork), value: colors)
        .motion(.easeInOut(duration: Tokens.Duration.sheet), value: deep)
        .accessibilityHidden(true)
        .task(id: cover) { await load() }
    }

    private static let centers: [UnitPoint] = [.topTrailing, .bottomLeading, .center]

    private func load() async {
        await Self.prime(cover, api: api)
        loadedTone = ArtworkColorCache.tones[cover ?? ""]
        loaded = ArtworkColorCache.colors[cover ?? ""] ?? []
    }
}

/// The system output volume (0...1), one for the whole app: it follows
/// `AVAudioSession.outputVolume` (the side buttons, Control Centre) and sets
/// the volume through the `MPVolumeView` a `VolumeTrack` keeps hidden in
/// its frame (the only public way). The Mac has none (its menu bar and keys
/// do it): the level stays full there.
@MainActor @Observable
final class SystemVolume {
    static let shared = SystemVolume()

    /// What the track and the speaker show.
    private(set) var level: Double
    /// A finger is on the track: the system's echoes of our own changes
    /// arrive late and would pull the fill back.
    @ObservationIgnored var dragging = false
    #if os(iOS)
    @ObservationIgnored private var observation: NSKeyValueObservation?
    /// The clear system volume views on screen (under each track): any live
    /// one's slider sets the volume.
    @ObservationIgnored private var setters: [WeakVolumeView] = []
    @ObservationIgnored private var routeObserver: NSObjectProtocol?
    #endif
    /// Until then a system change is an echo of our own `set` (they can
    /// arrive late and out of order) or a new route's level, not a press.
    @ObservationIgnored private var quietUntil = Date.distantPast
    /// Debug screenshots (`-VaultVolume 0.4`): the simulator has no volume to read or set.
    @ObservationIgnored private var fixed = false

    /// Counts changes that came from outside the app (the side buttons,
    /// Control Center), not the echoes of our own `set`.
    private(set) var outsideChanges = 0

    /// One step of the side buttons (and of VoiceOver's swipe).
    static let step = 1.0 / 16

    private init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-VaultVolume"), i + 1 < args.count, let v = Double(args[i + 1]) {
            level = min(max(v, 0), 1)
            fixed = true
            return
        }
        #endif
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        level = Double(session.outputVolume)
        // KVO calls on any thread: the closure is @Sendable and hops to the main actor
        observation = session.observe(\.outputVolume, options: [.new]) { @Sendable [weak self] _, change in
            guard let v = change.newValue else { return }
            Task { @MainActor in self?.systemChanged(Double(v)) }
        }
        // headphones and AirPlay bring their own level: show it, but it is no press
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                SystemVolume.shared.quietUntil = Date().addingTimeInterval(1)
                SystemVolume.shared.level = Double(AVAudioSession.sharedInstance().outputVolume)
            }
        }
        #else
        level = 1
        #endif
    }

    private func systemChanged(_ value: Double) {
        guard !dragging, Date() >= quietUntil else { return }
        // the echo of our own `set` repeats the level we already show
        guard abs(value - level) > 0.001 else { return }
        level = value
        outsideChanges += 1
    }

    /// Sets the system volume (and the fill at once, before the system answers).
    func set(_ value: Double) {
        let v = min(max(value, 0), 1)
        guard v != level else { return }
        level = v
        quietUntil = Date().addingTimeInterval(0.5)
        #if os(iOS)
        guard !fixed, let setter = setters.lazy.compactMap(\.view).last, let slider = Self.slider(in: setter) else { return }
        slider.setValue(Float(v), animated: false)
        slider.sendActions(for: .valueChanged)
        #endif
    }

    #if os(iOS)
    func register(_ view: MPVolumeView) {
        setters.removeAll { $0.view == nil || $0.view === view }
        setters.append(WeakVolumeView(view: view))
    }

    func unregister(_ view: MPVolumeView) {
        setters.removeAll { $0.view == nil || $0.view === view }
    }

    /// MPVolumeView's slider: a UISlider somewhere among its subviews.
    private static func slider(in view: UIView) -> UISlider? {
        for sub in view.subviews {
            if let s = sub as? UISlider { return s }
            if let s = slider(in: sub) { return s }
        }
        return nil
    }
    #endif
}

/// The volume track in the Apple TV style: a gray capsule with a white fill
/// and no knob, centred in its 44-pt strip. A drag anywhere on it moves the
/// level by how far the finger goes (not to where it lands) and the track
/// thickens while held; VoiceOver adjusts it in steps of 1/16. The side
/// buttons move the fill live. While it shows, the MPVolumeView under it keeps
/// the system volume HUD away.
struct VolumeTrack: View {
    var volume = SystemVolume.shared
    var thickness: CGFloat = Tokens.Spacing.s2
    var heldThickness: CGFloat = Tokens.Spacing.s3
    /// The music player: the level takes the cover's hue.
    var quiet = false
    /// The level changed (a drag, VoiceOver or the side buttons).
    var onAdjust: () -> Void = {}

    /// The level when the finger came down.
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(Tokens.Colors.mediaFill)
                if !(quiet && dragStart == nil) {
                    Rectangle().fill(Tokens.Colors.onMedia).frame(width: w * volume.level)
                }
            }
            .frame(height: dragStart == nil ? thickness : heldThickness)
            .clipShape(Capsule(style: .continuous))
            // over the clipped track, as the song's timeline (ThinBar)
            .overlay(alignment: .leading) {
                if quiet && dragStart == nil {
                    UnevenRoundedRectangle(topLeadingRadius: thickness / 2, bottomLeadingRadius: thickness / 2, style: .continuous)
                        .fill(Tokens.Colors.vibrantBar)
                        .frame(width: w * volume.level)
                        .blendMode(.plusLighter)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .heldDrag(onChanged: { g in
                if dragStart == nil {
                    dragStart = volume.level
                    volume.dragging = true
                }
                volume.set((dragStart ?? volume.level) + g.translation.width / w)
                onAdjust()
            }, onEnded: { _ in
                letGo()
                onAdjust()
            }, onCancel: letGo)
        }
        .frame(height: Tokens.Control.minHit)
        .motion(.easeOut(duration: Tokens.Duration.instant), value: dragStart == nil)
        // the side buttons glide; a finger is followed exactly
        .motion(dragStart != nil ? nil : .easeOut(duration: Tokens.Duration.instant), value: volume.level)
        #if os(iOS)
        // under the drawn track, its full size: a volume view the system
        // counts as visible (opaque, on screen) keeps its own HUD away
        .background {
            VolumeSetter(volume: volume).accessibilityHidden(true)
        }
        #endif
        .onChange(of: volume.level) { onAdjust() }
        .accessibilityElement()
        .accessibilityLabel(L10n.volume)
        .accessibilityValue(L10n.percent(Int((volume.level * 100).rounded())))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: volume.set(volume.level + SystemVolume.step)
            case .decrement: volume.set(volume.level - SystemVolume.step)
            @unknown default: break
            }
        }
    }

    /// The finger is off: the side buttons move the level again.
    private func letGo() {
        dragStart = nil
        volume.dragging = false
    }
}

/// The speaker whose waves show the level (`speaker.slash` at 0). The
/// caller gives it a fixed box: the symbols differ in width.
struct VolumeSpeaker: View {
    var volume = SystemVolume.shared

    var body: some View {
        Image(systemName: volume.level <= 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: volume.level)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

/// The system volume between a quiet and a loud speaker (Apple Music): the
/// slim track that thickens while held. The Mac has none (its menu bar and
/// keys do it), so the row is not shown there.
struct SystemVolumeSlider: View {
    var quiet = false

    var body: some View {
        #if os(iOS)
        HStack(spacing: Tokens.Spacing.s3) {
            speaker("speaker.fill")
            VolumeTrack(thickness: Tokens.Spacing.s1 + Tokens.Spacing.s0_5, heldThickness: Tokens.Spacing.s2 + Tokens.Spacing.s0_5, quiet: quiet)
            speaker("speaker.wave.3.fill")
        }
        .font(Tokens.Typography.caption)
        #endif
    }

    private func speaker(_ name: String) -> some View {
        Image(systemName: name)
            .foregroundStyle(quiet ? Tokens.Colors.vibrant : Tokens.Colors.onMedia2)
            .blendMode(quiet ? .plusLighter : .normal)
            .accessibilityHidden(true)
    }
}

#if os(iOS)
/// The system's volume view, kept in the hierarchy but invisible and
/// untouchable: its slider is how `SystemVolume` sets the volume, and while
/// it is on screen the system shows no volume HUD over ours.
private struct WeakVolumeView {
    weak var view: MPVolumeView?
}

private struct VolumeSetter: UIViewRepresentable {
    var volume: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        // opaque and full size, but drawn with clear images: the system
        // treats it as a volume control on screen (no HUD), the eye sees
        // only the track drawn above it; the drawn track takes the touches
        let clear = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        view.setMinimumVolumeSliderImage(clear, for: .normal)
        view.setMaximumVolumeSliderImage(clear, for: .normal)
        view.setVolumeThumbImage(clear, for: .normal)
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        volume.register(view)
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}

    static func dismantleUIView(_ view: MPVolumeView, coordinator: ()) {
        SystemVolume.shared.unregister(view)
    }
}
#endif

extension View {
    /// Optical centring of the skip symbols (gobackward / goforward): their
    /// arrowhead adds height on top, so the ring sits 10/254 of the image's
    /// height below its centre (measured on the rendered SF Symbols). Raise
    /// them by that much so the ring, not the box, is centred in the button.
    /// play.fill needs nothing: SF Symbols already shifts its triangle.
    func skipSymbolCentred() -> some View {
        visualEffect { content, proxy in content.offset(y: -proxy.size.height * 10 / 254) }
    }
}

/// `skipSymbolCentred()` for the go… skip symbols, nothing for the rest.
struct SkipCentring: ViewModifier {
    var systemImage: String

    func body(content: Content) -> some View {
        if systemImage.hasPrefix("gobackward") || systemImage.hasPrefix("goforward") {
            content.skipSymbolCentred()
        } else {
            content
        }
    }
}

/// Play / pause as in Apple Music and the TV app: the symbol shows what the
/// person asked for (it flips on the tap, never back and forth with the
/// buffering) and morphs with `.replace`; a spinner takes its place only
/// when the wait lasts (a short stall after play or a seek shows nothing).
/// The box never changes size, so nothing around it moves.
struct PlayPauseIcon: View {
    var playing: Bool
    /// Waiting for data: the spinner shows after `spinnerDelay`, or at once
    /// when it is already so on appear (the first load).
    var waiting: Bool
    var font: Font
    var size: CGFloat
    var color: Color
    var spinnerSize: SwiftUI.ControlSize

    @State private var spinner: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let spinnerDelay: Duration = .milliseconds(600)

    init(playing: Bool, waiting: Bool = false, font: Font, size: CGFloat, color: Color = Tokens.Colors.onMedia,
         spinnerSize: SwiftUI.ControlSize = .large) {
        self.playing = playing
        self.waiting = waiting
        self.font = font
        self.size = size
        self.color = color
        self.spinnerSize = spinnerSize
        _spinner = State(initialValue: waiting)
    }

    var body: some View {
        ZStack {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(font)
                .foregroundStyle(color)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                .opacity(spinner ? 0 : 1)
            if spinner {
                ProgressView().controlSize(spinnerSize).tint(color)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .motion(.snappy(duration: Tokens.Duration.quick), value: playing)
        .motion(.easeInOut(duration: Tokens.Duration.quick), value: spinner)
        .task(id: waiting) {
            guard waiting else { spinner = false; return }
            guard !spinner, (try? await Task.sleep(for: Self.spinnerDelay)) != nil else { return }
            spinner = true
        }
    }
}
