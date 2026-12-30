import Foundation

/// The reader settings of this device, the same JSON as the web's
/// (web/src/reader/prefs.ts) under the same key, `vault.reader.v1`.
/// Unknown or missing values fall back to the defaults, like `loadPrefs`.
public struct ReaderPrefs: Codable, Sendable, Hashable {
    /// The Apple Books themes. `night` is not a card: it is how «Оригинал»
    /// and «Жирная» render in the dark appearance (the web's «Ночь»), and a
    /// stored «night» (the old third theme) decodes to «Тихая».
    public enum Theme: String, Codable, Sendable, CaseIterable {
        case original, quiet, paper, bold, calm, focus, night

        /// The «Темы и настройки» cards, in the Books order.
        public static let cards: [Theme] = [.original, .quiet, .paper, .bold, .calm, .focus]
        /// The cards: `night` is a rendering, never a choice.
        public static var allCases: [Theme] { cards }

        /// A stored value: the old «night» is «Тихая», unknown values nil.
        public init?(stored: String) {
            if stored == "night" { self = .quiet } else { self.init(rawValue: stored) }
        }

        /// The page colour (prefs.ts THEMES).
        public var background: String {
            switch self {
            case .original, .bold: "#ffffff"
            case .quiet: "#4a4a4d"
            case .paper: "#f8f1e3"
            case .calm: "#ede0c8"
            case .focus: "#fffbf0"
            case .night: "#000000"
            }
        }

        /// The text colour.
        public var foreground: String {
            switch self {
            case .original: "#1c1c1e"
            case .bold: "#000000"
            case .quiet: "#d4d4d6"
            case .paper: "#3b2f22"
            case .calm: "#4a3a26"
            case .focus: "#28241e"
            case .night: "#d1d1d6"
            }
        }

        /// A dark page (light panels text, the dark status bar).
        public var isDark: Bool { self == .quiet || self == .night }

        /// The theme as drawn: «Оригинал» and «Жирная» follow the dark appearance, like Books.
        public func rendered(dark: Bool) -> Theme {
            dark && (self == .original || self == .bold) ? .night : self
        }
    }

    public enum Font: String, Codable, Sendable, CaseIterable {
        case system, georgia, iowan
    }

    public enum Columns: String, Codable, Sendable, CaseIterable {
        case auto, one
    }

    public enum Margin: String, Codable, Sendable, CaseIterable {
        case narrow, normal, wide

        /// The side margin of the text column, in % (prefs.ts MARGINS).
        public var percent: Int {
            switch self {
            case .narrow: 4
            case .normal: 7
            case .wide: 12
            }
        }
    }

    /// «Межстрочный интервал» (prefs.ts LINE_SPACINGS).
    public enum LineSpacing: String, Codable, Sendable, CaseIterable {
        case tight, normal, loose
    }

    public static let storageKey = "vault.reader.v1"
    public static let minScale = 0.8
    public static let maxScale = 2.0
    public static let scaleStep = 0.1

    /// 0.8…2.0 on the 0.1 grid (kept there on every set).
    public var fontScale: Double {
        didSet {
            let clamped = Self.clampScale(fontScale)
            if clamped != fontScale { fontScale = clamped }
        }
    }
    public var theme: Theme
    public var font: Font
    public var columns: Columns
    public var margin: Margin
    public var lineSpacing: LineSpacing
    /// «Жирный текст».
    public var bold: Bool
    /// «Выравнивание по ширине»; nil: justified except in a phone-width column (the web's rule).
    public var justify: Bool?

    public init(fontScale: Double = 1, theme: Theme = .original, font: Font = .system, columns: Columns = .auto, margin: Margin = .normal,
                lineSpacing: LineSpacing = .normal, bold: Bool = false, justify: Bool? = nil) {
        self.fontScale = Self.clampScale(fontScale)
        self.theme = theme
        self.font = font
        self.columns = columns
        self.margin = margin
        self.lineSpacing = lineSpacing
        self.bold = bold
        self.justify = justify
    }

    /// What the page draws in: the theme as rendered in this appearance
    /// (the stored prefs keep «Оригинал»).
    public func rendered(dark: Bool) -> ReaderPrefs {
        var p = self
        p.theme = theme.rendered(dark: dark)
        // a dark «Жирная» is a bold black page
        if theme == .bold { p.bold = true }
        return p
    }

    /// Rounds to the 10 % grid and keeps it in 80–200 % (prefs.ts clampScale).
    public static func clampScale(_ v: Double) -> Double {
        guard v.isFinite else { return 1 }
        return min(maxScale, max(minScale, (v * 10).rounded() / 10))
    }

    public var canShrink: Bool { fontScale > Self.minScale }
    public var canGrow: Bool { fontScale < Self.maxScale }

    /// «Уменьшить текст» (−1) / «Увеличить текст» (+1).
    public func scaled(by steps: Int) -> ReaderPrefs {
        var p = self
        p.fontScale = fontScale + Double(steps) * Self.scaleStep
        return p
    }

    private enum CodingKeys: String, CodingKey { case fontScale, theme, font, columns, margin, lineSpacing, bold, justify }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: RawRepresentable>(_ key: CodingKeys, _ fallback: T) -> T where T.RawValue == String {
            ((try? c.decodeIfPresent(String.self, forKey: key)) ?? nil).flatMap(T.init(rawValue:)) ?? fallback
        }
        let scale = (try? c.decodeIfPresent(Double.self, forKey: .fontScale)) ?? nil
        let theme = ((try? c.decodeIfPresent(String.self, forKey: .theme)) ?? nil).flatMap(Theme.init(stored:)) ?? .original
        self.init(fontScale: scale ?? 1, theme: theme, font: value(.font, Font.system),
                  columns: value(.columns, Columns.auto), margin: value(.margin, Margin.normal),
                  lineSpacing: value(.lineSpacing, LineSpacing.normal),
                  bold: ((try? c.decodeIfPresent(Bool.self, forKey: .bold)) ?? nil) ?? false,
                  justify: (try? c.decodeIfPresent(Bool.self, forKey: .justify)) ?? nil)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fontScale, forKey: .fontScale)
        try c.encode(theme, forKey: .theme)
        try c.encode(font, forKey: .font)
        try c.encode(columns, forKey: .columns)
        try c.encode(margin, forKey: .margin)
        try c.encode(lineSpacing, forKey: .lineSpacing)
        try c.encode(bold, forKey: .bold)
        try c.encodeIfPresent(justify, forKey: .justify)
    }

    /// The stored prefs, or the defaults (nothing stored, or unreadable).
    public static func load(from defaults: UserDefaults) -> ReaderPrefs {
        guard let raw = defaults.string(forKey: storageKey),
              let p = try? JSONDecoder().decode(ReaderPrefs.self, from: Data(raw.utf8))
        else { return ReaderPrefs() }
        return p
    }

    /// Stores the prefs as the web's JSON string.
    public func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.storageKey)
    }
}
