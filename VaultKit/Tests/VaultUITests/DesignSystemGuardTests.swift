import Foundation
import Testing

/// The design-system guard: a view takes its colours, spacing and glass from
/// Theme (Tokens, `.glass`, `.surface`) and its controls from Components. It
/// reads VaultUI and the other sources that draw (`otherRoots`: the app
/// target, the widgets, whose token file is `WidgetLook.swift`, and the rest
/// of the package). Outside the token files this test fails on (Components
/// only on the colour, font, size, stroke, padding and spacing rules)
///
/// - a material (`.ultraThinMaterial`, `.regularMaterial`, …) — glass is
///   the system Liquid Glass through `.glass(...)`;
/// - a raw `.glassEffect(` or `GlassEffectContainer` — use `.glass(...)` /
///   `GlassGroup`, which keep the Reduce Transparency fallback;
/// - a literal colour (`Color(red:…)`, `Color(hex: 0x…)`, `UIColor(white:…)`,
///   `Color.white`, `.black` or `.red` as a style, `#colorLiteral`,
///   `Tokens.Colors.x.opacity(0.3)`) — add a token;
/// - a literal padding or stack spacing (`.padding(12)`, `spacing: 6`) —
///   use `Tokens.Spacing` (`spacing: 0` is allowed);
/// - a one-off selector (`.pickerStyle(.segmented)`, a hand-made row of
///   segment buttons) — use `SegmentedControl`;
/// - an animation that ignores Reduce Motion (`withAnimation(.easeIn)`,
///   `.animation(.spring, value:)`) — use `.motion(_, value:)`,
///   `Motion.run`, or gate on `reduceMotion` in the same line;
/// - a fixed font size (`.system(size: 17)`) or a raw text style
///   (`.font(.footnote)`) — use a `Tokens.Typography` role (all are text
///   styles, so Dynamic Type applies);
/// - a literal frame size, corner radius, shadow radius, line width or grid
///   minimum — use `Tokens.Control`, `Tokens.Card`, `Tokens.Radius`,
///   `Tokens.Shadow`, `Tokens.Stroke` (`height: 0` is allowed) — also when it
///   hides in a constant named after a size or in a branch;
/// - a worded «Закрыть» / «Назад» / «Готово» button — close, back and done
///   are icons (`SheetCloseButton`, `SheetBackButton`, `SheetConfirmButton`,
///   `IconButton`), other actions are `ActionButton`;
/// - a `.confirmationDialog`: on a row it is a bubble over the rows above it
///   that does not say what it asks about — use `.alert` with the thing's name;
/// - a hand-made button: a `ButtonStyle` of its own, or interactive glass
///   drawn behind a label, instead of the system `.glass` /
///   `.glassProminent` styles (`ActionButton`, `IconButton`, `ChipButton`,
///   `.actionButtonStyle`, `.menuButtonStyle`…); the pre-glass `.bordered`
///   styles are out too.
///
/// `allowList` names the few places that may break a rule, and why.
@Suite struct DesignSystemGuardTests {
    struct Rule {
        var name: String
        var pattern: String
    }

    static let rules = [
        Rule(name: "material", pattern: #"\b(ultraThin|thin|regular|thick|ultraThick|bar)Material\b"#),
        Rule(name: "raw glass", pattern: #"\.glassEffect\(|GlassEffectContainer"#),
        Rule(name: "literal colour", pattern: #"\b(UI|NS|CG)?Color\((red|white|hue|hex: *0x|rgba|\.sRGB|srgbRed|displayP3Red|gray:|genericGrayGamma)|(?<!Annotation\.)\b(Color|UIColor|NSColor)\.(white|black|gray|red|green|blue|orange|yellow|pink|purple|cyan|mint|teal|indigo|brown)\b|[(:,] *\.(white|black|gray|red|green|blue|orange|yellow|pink|purple|cyan|mint|teal|indigo|brown)\b|#colorLiteral"#),
        Rule(name: "derived colour", pattern: #"Tokens\.Colors\.\w+\.opacity\("#),
        Rule(name: "literal padding", pattern: #"\.padding\((\.[a-zA-Z]+, *)?\d+(\.\d+)?\)|\.padding\(\[[^\]]*\], *\d"#),
        Rule(name: "literal spacing", pattern: #"spacing: *[1-9]\d*(\.\d+)?\b"#),
        Rule(name: "ungated animation", pattern: #"^(?!.*(reduceMotion|reduce:)).*(withAnimation\(|\.animation\(.*value:)"#),
        Rule(name: "fixed font size", pattern: #"\.system\(size:"#),
        Rule(name: "raw text style", pattern: #"\.font\(\.(largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2)\b"#),
        Rule(name: "literal frame", pattern: #"\.frame\([^)]*\b(width|height|minWidth|maxWidth|minHeight|maxHeight|idealWidth|idealHeight): *([1-9]|0\.)"#),
        Rule(name: "literal radius", pattern: #"cornerRadius: *\d"#),
        Rule(name: "literal shadow", pattern: #"\.shadow\([^)]*radius: *\d"#),
        Rule(name: "literal stroke", pattern: #"lineWidth: *\d"#),
        Rule(name: "literal duration", pattern: #"duration: *\d"#),
        Rule(name: "literal size", pattern: #"(Avatar|LogoMark)\([^)]*size: *\d|scaleEffect\(\d|cornerRadius: *[^,)]*\? *\d"#),
        Rule(name: "literal grid", pattern: #"GridItem\(\.(adaptive|fixed)\((minimum: *)?\d"#),
        // the same sizes one step away from the modifier: a constant named after a size, a branch, a named font
        Rule(name: "literal size constant", pattern: #"\b(let|var) \w*([wW]idth|[hH]eight|[sS]ize|[iI]nset|[rR]adius|[fF]ont)(Compact|Wide)?: *(CGFloat|Font) *[={] *(\.?[1-9]|\.(largeTitle|title|headline|subheadline|body|callout|footnote|caption))"#),
        Rule(name: "literal frame branch", pattern: #"\.frame\([^)]*\b(width|height|minWidth|maxWidth|minHeight|maxHeight|idealWidth|idealHeight): *[^,)]*[?:] *[1-9]"#),
        Rule(name: "literal named font size", pattern: #"\.custom\([^)]*size: *\d"#),
        // one-of-a-few selectors are SegmentedControl (the system segmented picker)
        Rule(name: "worded close/back/done", pattern: #"(Button|ActionButton)\(L10n\.(close|back|done)\b|cancelTitle: *L10n\.close"#),
        // buttons are the system glass styles (Components/Buttons.swift wraps them)
        Rule(name: "pre-glass button style", pattern: #"\.buttonStyle\(\.(bordered|borderedProminent)\)"#),
        Rule(name: "hand-made button style", pattern: #":\s*(Primitive)?ButtonStyle\b"#),
        Rule(name: "hand-made glass button", pattern: #"interactive: *true|\.glassCircle\("#),
        // since iOS 26 a dialog is a bubble at the view it is set on: on a row it covers the rows above and names nothing
        Rule(name: "dialog bubble", pattern: #"\.confirmationDialog\("#),
        Rule(name: "one-off selector", pattern: #"\.pickerStyle\(\.segmented\)|\bChoiceChip\b|func segments\b|ChipButtonStyle\(selected"#),
    ]

    /// (file under VaultUI, or under the repo for `otherRoots`, rule) → why it may.
    static let allowList: [String: String] = [
        // Each is set on the very button that asks, which stands alone.
        "Music/PlaylistView.swift|dialog bubble": "the playlist's Delete",
        "Components/CacheSection.swift|dialog bubble": "the cache's Clear",
        "Offline/DownloadsView.swift|dialog bubble": "the selection bar's Delete (the rows ask by an alert)",
        // AVPlayerLayer is a CALayer: it takes a CGColor, not a SwiftUI style.
        "Player/PlayerLayerView.swift|literal colour": "AVPlayerLayer background (CGColor)",
        // A card's press scale and pointer lift: no system style draws a bare lockup.
        "Components/Buttons.swift|hand-made button style": "CardButtonStyle (press scale + hover lift)",
        // «Следующая серия» fills left to right while it counts down: no system style does that.
        "Player/PlayerChrome.swift|hand-made button style": "the countdown pill",
        // The PiP + AirPlay cluster is one glass capsule holding two system
        // buttons; the transport's −10 / play / +10 are larger than any system
        // control size (glassCircle).
        "Player/PlayerChrome.swift|hand-made glass button": "the PiP and AirPlay cluster, the transport circles",
        // The video player's controls over the picture are drawn at the full
        // 44-pt target (the TV app's size); the system glass button draws ~36 or ~50.
        "Components/Buttons.swift|hand-made glass button": "MediaGlassButtonStyle (the player's 44-pt circle and capsule), AvatarGlassButtonStyle (the toolbar avatar)",
        // Colours computed from the artwork's pixels.
        "Components/ArtworkColors.swift|literal colour": "colours sampled from the image",
        // The brand mark is drawn in white glass layers on its own gradient.
        "Components/LogoMark.swift|literal colour": "the brand mark's own drawing",
        // Alpha masks: black and clear are opacity, not colour.
        "Components/ThinBar.swift|literal colour": "fade masks",
        "VaultKit/Sources/VaultCore/Playback/LocalMedia.swift|one-off selector": "a model's play segments, not a view",
        "VaultKit/Sources/VaultCore/Widgets/SharedPalette.swift|literal size constant": "the tokens shared with the widgets",
        "Components/LogoMark.swift|literal size constant": "the brand mark's own geometry",
        // The least size of the archived Mac window (#if os(macOS)).
        "App/VaultApp.swift|literal frame": "macOS only, not built",
        // The initial scales with the avatar's size, not with Dynamic Type.
        "Components/Avatar.swift|fixed font size": "initial sized to the avatar",
    ]

    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    static var sourceRoot: URL { repoRoot.appending(path: "VaultKit/Sources/VaultUI") }

    /// What draws besides VaultUI, from the repo's root.
    static let otherRoots = ["App", "Widgets", "VaultKit/Sources/VaultCore", "VaultKit/Sources/VaultReaderWeb",
                             "VaultKit/Sources/VaultVoice"]

    /// Theme defines the system. Components build it, so they may use glass,
    /// selectors and button styles directly, but they take colours, fonts,
    /// sizes and strokes from Theme like any view.
    static let exempt = ["Theme/", "Widgets/WidgetLook.swift"]
    static let componentRules: Set<String> = ["literal colour", "fixed font size", "raw text style", "literal frame",
                                              "literal radius", "literal shadow", "literal duration", "literal size", "literal stroke", "literal grid", "literal padding",
                                              "literal spacing", "literal size constant", "literal frame branch",
                                              "literal named font size", "hand-made button style", "hand-made glass button"]

    static func swiftFiles(under root: URL) throws -> [URL] {
        try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
    }

    @Test func viewsUseTheDesignSystem() throws {
        var files = try Self.swiftFiles(under: Self.sourceRoot)
            .map { (name: String($0.path.dropFirst(Self.sourceRoot.path.count + 1)), url: $0) }
        #expect(files.count > 50, "found \(files.count) sources under \(Self.sourceRoot.path)")
        for dir in Self.otherRoots {
            let found = try Self.swiftFiles(under: Self.repoRoot.appending(path: dir))
                .map { (name: String($0.path.dropFirst(Self.repoRoot.path.count + 1)), url: $0) }
            #expect(!found.isEmpty, "no sources under \(dir)")
            files += found
        }
        var problems: [String] = []
        for (rel, file) in files {
            if Self.exempt.contains(where: rel.hasPrefix) { continue }
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            let component = rel.hasPrefix("Components/")
            for rule in Self.rules where Self.allowList["\(rel)|\(rule.name)"] == nil
                && (!component || Self.componentRules.contains(rule.name)) {
                let regex = try NSRegularExpression(pattern: rule.pattern)
                for (i, line) in lines.enumerated() {
                    let code = line.components(separatedBy: "//").first ?? line
                    if regex.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil {
                        problems.append("\(rel):\(i + 1) \(rule.name): \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
        #expect(problems.isEmpty, Comment(rawValue: "\(problems.count) design-system violations:\n" + problems.joined(separator: "\n")))
    }

    /// The app target's two colour assets (the launch screen, the system's
    /// accent) are the tokens' values: an asset catalogue cannot name a token.
    @Test func theAssetColoursAreTheTokens() throws {
        for (asset, hex) in [("LaunchBackground", "000000"), ("AccentColor", "0A84FF")] {
            let url = Self.repoRoot.appending(path: "App/Assets.xcassets/\(asset).colorset/Contents.json")
            let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let color = try #require((json["colors"] as? [[String: Any]])?.first?["color"] as? [String: Any])
            let parts = try #require(color["components"] as? [String: String])
            let value = ["red", "green", "blue"].compactMap { parts[$0]?.dropFirst(2) }.joined()
            #expect(value.uppercased() == hex, "\(asset) is \(value)")
        }
        let tokens = try String(contentsOf: Self.sourceRoot.appending(path: "Theme/Tokens.swift"), encoding: .utf8)
        #expect(tokens.contains("static let bg = Color(hex: 0x000000)") && tokens.contains("static let accent = Color(hex: 0x0A84FF)"))
    }

    @Test func theGuardCatchesViolations() throws {
        let samples = [
            ("material", ".background(.ultraThinMaterial)"),
            ("raw glass", ".glassEffect(.regular, in: Circle())"),
            ("literal colour", ".fill(Color.white)"),
            ("literal colour", ".foregroundStyle(.black)"),
            ("literal colour", "Color(hex: 0x1C1C1E)"),
            ("literal colour", "UIColor(white: 0.45, alpha: 0.35).setFill()"),
            ("literal colour", "Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)"),
            ("literal colour", ".foregroundStyle(.red)"),
            ("literal colour", ".tint(on ? .yellow : nil, .green)"),
            ("derived colour", "Tokens.Colors.label.opacity(0.85)"),
            ("literal padding", ".padding(.horizontal, 6)"),
            ("literal padding", ".padding(10)"),
            ("literal spacing", "HStack(spacing: 2) {"),
            ("ungated animation", "withAnimation(.easeInOut(duration: 0.8)) { index += 1 }"),
            ("ungated animation", ".animation(.spring(duration: 0.3), value: open)"),
            ("fixed font size", ".font(.system(size: 17, weight: .semibold))"),
            ("hand-made button style", "struct PillStyle: ButtonStyle {"),
            ("hand-made glass button", ".glass(in: Capsule(), interactive: true)"),
            ("pre-glass button style", ".buttonStyle(.borderedProminent)"),
            ("raw text style", ".font(.largeTitle.bold())"),
            ("raw text style", ".font(.footnote)"),
            ("literal frame", "LoadingView().frame(minHeight: 300)"),
            ("literal frame", ".frame(height: 0.5)"),
            ("literal radius", "RoundedRectangle(cornerRadius: 16, style: .continuous)"),
            ("literal shadow", ".shadow(color: Tokens.Colors.shadow, radius: 3, x: 0, y: 1)"),
            ("literal stroke", ".strokeBorder(Tokens.Colors.hairline, lineWidth: 0.5)"),
            ("literal duration", ".animation(reduceMotion ? nil : .spring(duration: 0.3), value: open)"),
            ("literal size", "Avatar(name: me.name, avatar: me.avatar, size: 32)"),
            ("literal size", "SaveIcon(state: state).scaleEffect(0.8)"),
            ("literal size", "RoundedRectangle(cornerRadius: round ? 1000 : radius)"),
            ("literal grid", "GridItem(.adaptive(minimum: 150), spacing: Tokens.Spacing.s3)"),
            ("literal size constant", "static var playSize: CGFloat { 84 }"),
            ("literal size constant", "static let width: CGFloat = 176"),
            ("literal size constant", "static var seekFont: Font { .largeTitle }"),
            ("literal frame branch", ".frame(maxWidth: wide ? 560 : .infinity)"),
            ("literal frame branch", ".frame(width: compact ? Tokens.Control.thumb : 60)"),
            ("literal named font size", ".custom(\"Georgia\", size: 17, relativeTo: .body)"),
            ("dialog bubble", ".confirmationDialog(L10n.delete, isPresented: $asking) {"),
            ("one-off selector", "private func segments<T: Hashable>(_ values: [T]) -> some View {"),
        ]
        for (name, sample) in samples {
            let rule = try #require(Self.rules.first { $0.name == name })
            let regex = try NSRegularExpression(pattern: rule.pattern)
            #expect(regex.firstMatch(in: sample, range: NSRange(sample.startIndex..., in: sample)) != nil, "\(name) missed \(sample)")
        }
        // the reader's highlight colours are a model's names, not colours of the palette
        let fine = ["HighlightSwatch(color: Annotation.Color.yellow)", ".animation(reduceMotion ? nil : .spring(), value: open)", "Motion.run(.snappy, reduce: reduceMotion) { x = 1 }", ".motion(.easeOut, value: held)", ".padding(.horizontal, Tokens.Spacing.s4)", "VStack(spacing: 0) {", ".fill(Tokens.Colors.label)", "Color.clear",
                    "Color.clear.frame(height: 0)", ".font(Tokens.Typography.caption)", ".frame(maxWidth: .infinity, minHeight: Tokens.Control.minHit)",
                    ".buttonStyle(.glassProminent)", ".buttonStyle(.glass)",
                    "static let swipeDistance: CGFloat = 50", "static let rowHeight: CGFloat = Tokens.Control.height",
                    ".frame(maxWidth: wide ? Tokens.Control.sheetWidth : .infinity)"]
        for sample in fine {
            for rule in Self.rules {
                let regex = try NSRegularExpression(pattern: rule.pattern)
                #expect(regex.firstMatch(in: sample, range: NSRange(sample.startIndex..., in: sample)) == nil, "\(rule.name) flagged \(sample)")
            }
        }
    }
}
