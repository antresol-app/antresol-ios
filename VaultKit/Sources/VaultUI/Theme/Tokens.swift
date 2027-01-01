import SwiftUI
import VaultCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Design tokens ported 1:1 from web/src/design/tokens.css (dark only).
public enum Tokens {
    public enum Colors {
        // Surfaces
        public static let bg = Color(hex: 0x000000)
        public static let bgRaised = Color(hex: 0x121214)
        public static let bgElevated = Color(hex: SharedPalette.bgElevated)
        public static let fill1 = Color(rgba: 120, 120, 128, 0.36)
        public static let fill2 = Color(rgba: 120, 120, 128, 0.24)
        public static let fill3 = Color(rgba: 118, 118, 128, 0.16)
        public static let fill4 = Color(rgba: 118, 118, 128, 0.10)
        // Labels (HIG dark)
        public static let label = Color(hex: SharedPalette.label)
        // Increase Contrast raises the secondary labels (HIG Color and Contrast)
        public static let label2 = Color(rgba: SharedPalette.label2Base.red, SharedPalette.label2Base.green, SharedPalette.label2Base.blue,
                                        SharedPalette.label2Opacity, increased: 0.82)
        public static let label3 = Color(rgba: 235, 235, 245, 0.36, increased: 0.6)
        public static let labelInverse = Color(hex: 0x000000)
        /// The unfilled part of a bar on a white button.
        public static let labelInverse3 = Color(rgba: 0, 0, 0, 0.25)
        public static let separator = Color(rgba: 255, 255, 255, 0.10)
        public static let hairline = Color(rgba: 255, 255, 255, 0.12)
        // Tint
        public static let accent = Color(hex: 0x0A84FF)
        public static let red = Color(hex: 0xFF453A)
        public static let green = Color(hex: 0x30D158)
        public static let orange = Color(hex: 0xFF9F0A)
        // On media (video, the full player's blurred art): white labels and fills
        public static let onMedia = Color(hex: 0xFFFFFF)
        public static let onMedia2 = Color(rgba: 255, 255, 255, SharedPalette.onMedia2Opacity)
        public static let onMedia3 = Color(rgba: 255, 255, 255, 0.4)
        /// A track or a selected-control fill on media.
        public static let mediaFill = Color(rgba: 255, 255, 255, SharedPalette.mediaFillOpacity)
        /// The unplayed part of a book's timeline (Apple Podcasts).
        public static let mediaTrack = Color(rgba: 255, 255, 255, 0.27)
        /// The video timeline's track (the Apple TV app: white at 35 %, measured on the
        /// owner's iPhone screenshot over black).
        public static let videoTrack = Color(rgba: 255, 255, 255, 0.35)
        public static let mediaFillSubtle = Color(rgba: 255, 255, 255, SharedPalette.mediaFillSubtleOpacity)
        // Scrims and shadows over artwork and video
        public static let scrimLight = Color(rgba: 0, 0, 0, 0.35)
        public static let scrim = Color(rgba: 0, 0, 0, 0.55)
        /// The music player's wash over a cover's one tone, top to bottom
        /// (Apple Music greys it towards the bottom); the queue's is deeper,
        /// grey at the top and warm below, and shaded on the leading side.
        public static let playerWash: [Gradient.Stop] = [
            .init(color: Color(rgba: 34, 32, 31, 0.18), location: 0), .init(color: Color(rgba: 34, 32, 31, 0.4), location: 0.45),
            .init(color: Color(rgba: 34, 32, 31, 0.6), location: 0.68), .init(color: Color(rgba: 34, 32, 31, 0.86), location: 1),
        ]
        public static let queueWash: [Gradient.Stop] = [
            .init(color: Color(rgba: 48, 46, 44, 0.76), location: 0), .init(color: Color(rgba: 48, 46, 44, 0.68), location: 0.2),
            .init(color: Color(rgba: 48, 46, 44, 0.56), location: 0.4), .init(color: Color(rgba: 42, 44, 42, 0.5), location: 0.55),
            .init(color: Color(rgba: 32, 31, 30, 0.52), location: 0.7), .init(color: Color(rgba: 26, 26, 24, 0.6), location: 0.82),
            .init(color: Color(rgba: 26, 20, 18, 0.72), location: 1),
        ]
        public static let queueShade = Color(rgba: 0, 0, 0, 0.1)
        /// Laid over a cover's colour with plus-lighter (Apple Music's
        /// secondary parts take its hue): a capsule's fill, the quietest
        /// text, secondary text and glyphs, a chosen circle.
        public static let vibrantFill = Color(rgba: 255, 255, 255, 0.08)
        public static let vibrantFaint = Color(rgba: 255, 255, 255, 0.22)
        public static let vibrant = Color(rgba: 255, 255, 255, 0.42)
        /// The played part of a song's timeline and of the volume.
        public static let vibrantBar = Color(rgba: 255, 255, 255, 0.28)
        public static let vibrantStrong = Color(rgba: 255, 255, 255, 0.5)
        public static let scrimHeavy = Color(rgba: 0, 0, 0, 0.75)
        public static let shadow = Color(rgba: 0, 0, 0, 0.5)
        /// A cover's placeholder in the car, its square and its glyph: drawn once, so a neutral grey that reads on
        /// the car's light and dark screens.
        public static let carPlaceholder = Color(rgba: 115, 115, 115, 0.35)
        public static let carPlaceholderSymbol = Color(rgba: 128, 128, 128, 1)
        /// A small mark on artwork (watched, play, the avatar's lock): a solid
        /// dark disc, not glass — glass is for controls, not content.
        public static let badgeScrim = scrim
        /// The soft shadow under a glyph on a gradient (an avatar's initial).
        public static let glyphShadow = Color(rgba: 0, 0, 0, 0.18)
        /// The video / comic stage.
        public static let stage = Color(hex: 0x000000)
        // Reduce Transparency stand-ins for Liquid Glass
        public static let glassFallbackDark = Color(hex: 0x2C2C2E)
        public static let glassFallbackLight = Color(hex: 0xF2F2F7)
        /// The four highlight colours (web reader/highlights.ts HIGHLIGHT_FILL), drawn at 30 % over the page.
        public static let highlightYellow = Color(hex: 0xFFD60A)
        public static let highlightGreen = Color(hex: 0x30D158)
        public static let highlightBlue = Color(hex: 0x40A9FF)
        public static let highlightPink = Color(hex: 0xFF6FAE)
    }

    /// The reader shell's palettes per page theme (light, sepia, dark).
    public enum Reader {
        public static let lightLabel = Color(hex: 0x1C1C1E)
        public static let lightLabel2 = Color(rgba: 60, 60, 67, 0.6)
        public static let lightAccent = Color(hex: 0x007AFF)
        public static let sepiaLabel = Color(hex: 0x3B2F22)
        public static let sepiaLabel2 = Color(rgba: 59, 47, 34, 0.6)
        public static let sepiaAccent = Color(hex: 0x9A5B13)
        public static let darkLabel = Color(hex: 0xF2F2F7)
        public static let darkLabel2 = Color(rgba: 235, 235, 245, 0.6)
        public static let nightLabel2 = Color(rgba: 235, 235, 245, 0.55)
        public static let darkAccent = Color(hex: 0x0A84FF)
        /// The progress track: label2 at this opacity.
        public static let trackOpacity = 0.35
        /// Separators in the menu panel: label2 at this opacity.
        public static let separatorOpacity = 0.25
        /// The chrome's glass is tinted with the page's colour at this
        /// opacity: on «Бумага» it reads as sepia glass, not a white disc.
        public static let glassTintOpacity = 0.55
        /// The widest the progress scale gets (it opens from the page counter).
        public static let scrubberWidth: CGFloat = 320
        /// From this width a reader is a wide one (a comic may show two pages side by side).
        /// Nonisolated: a geometry reading compares with it off the main actor.
        public nonisolated static let wideWidth: CGFloat = 700
        /// The menu panel opening: a slight bounce, its parts growing from this share.
        public static let menuBounce = 0.15
        public static let popScale: CGFloat = 0.85
    }

    public enum Radius {
        public static let card: CGFloat = 12
        public static let cardSmall: CGFloat = 10
        public static let control: CGFloat = 12
        public static let sheet: CGFloat = 20
        /// Thumbnails in rows (track covers, the mini player's art).
        public static let thumb = SharedPalette.thumbRadius
        /// The callout over a held timeline.
        public static let callout: CGFloat = 15
        /// The card of the full player while it is dragged (the device's corner).
        public static let device: CGFloat = 44
        /// Small badges («HD», «12+», subtitles).
        public static let badge: CGFloat = 6
        /// The large episode cards of a series page (the TV app's carousel).
        public static let largeCard: CGFloat = 20
        /// The reader's theme swatches (Apple Books).
        public static let swatch: CGFloat = 16
    }

    /// Line widths.
    public enum Stroke {
        /// The hairline round artwork and between rows.
        public static let hairline: CGFloat = 0.5
        /// An Increase Contrast outline, a divider, an unfilled badge.
        public static let regular: CGFloat = 1
        /// The ring round a selected colour or tile.
        public static let selection: CGFloat = 2
        /// A download's progress ring.
        public static let ring: CGFloat = 2.5
    }

    /// Shadows that are not the artwork's (`Colors.shadow`, radius from Spacing).
    public enum Shadow {
        /// Subtitles and glyphs over pictures: a tight shadow for legibility.
        public static let textRadius: CGFloat = 3
        public static let textY: CGFloat = 1
    }

    /// The 4-pt grid (--s-1 … --s-16).
    public enum Spacing {
        /// Half a step: hairline gaps inside badges and two-line labels.
        public static let s0_5 = SharedPalette.s0_5
        public static let s1 = SharedPalette.s1
        public static let s2: CGFloat = 8
        public static let s3: CGFloat = 12
        public static let s4: CGFloat = 16
        public static let s5: CGFloat = 20
        public static let s6: CGFloat = 24
        public static let s8: CGFloat = 32
        public static let s10: CGFloat = 40
        public static let s12: CGFloat = 48
        public static let s16: CGFloat = 64
        /// The page's horizontal margin (HIG: 20 on iPhone and iPad, 32 in a Mac window).
        public static let gutter: CGFloat = {
            #if os(macOS)
            32
            #else
            20
            #endif
        }()
    }

    /// Typography roles (system text styles, so Dynamic Type works). Every
    /// page uses the same hierarchy: eyebrow → title → subtitle → meta.
    public enum Typography {
        /// «ФИЛЬМ», «АУДИОКНИГА» above a page title.
        public static let eyebrow = Font.caption.weight(.semibold)
        /// The letter spacing of an eyebrow.
        public static let eyebrowTracking: CGFloat = 1.2
        /// A screen's own large title where there is no navigation bar
        /// (the sign-in screens), and the episode number on a missing still.
        public static let screenTitle = Font.largeTitle.bold()
        /// The title of an item, album, artist, book or audiobook page.
        public static let pageTitle = Font.title.bold()
        /// The artist / author under the page title.
        public static let pageSubtitle = Font.title3
        /// The video player's small line over its title («S1, E2 · Title», a film's
        /// year): the TV app's player.
        public static let playerContext = Font.subheadline.weight(.semibold)
        /// The video player's title (the series, or the film): one line, the TV app's size.
        public static let playerTitle = Font.title2.bold()
        /// The video player's −10 / +10 and play / pause glyphs.
        public static let videoSeek = Font.largeTitle
        public static let videoPlay = Font.largeTitle.weight(.semibold)
        /// A named font takes a size that Dynamic Type scales: the body and the subheadline at the default text size.
        public static let bodySize: CGFloat = 17
        public static let subheadlineSize: CGFloat = 15
        /// The meta line («Рок · 2019 · Lossless») and secondary page lines.
        public static let meta = Font.subheadline
        /// A section header («Популярные песни», «Главы», shelf titles).
        public static let section = Font.title2.bold()
        /// A sub-section header («Диск 2», a group in a list).
        public static let subsection = Font.headline
        /// Running text (descriptions, overviews).
        public static let body = Font.body
        /// A card's title and its second line.
        public static let cardTitle = Font.subheadline.weight(.semibold)
        /// The name on a «Поиск» section tile (bold white on its gradient).
        public static let sectionTile = Font.subheadline.bold()
        /// The name on a search category tile (bold white over its artwork).
        public static let categoryTile = Font.headline.weight(.bold)
        public static let rowTitle = Font.body
        /// A selected or emphasised row title (a chosen option, a download's name).
        public static let rowTitleStrong = Font.body.weight(.semibold)
        /// The glyph in a row's square thumbnail («＋ New Playlist»).
        public static let rowSymbol = Font.title3.weight(.semibold)
        public static let rowSubtitle = Font.subheadline
        /// A queued song's artist (Apple Music).
        public static let rowSubtitleSmall = Font.footnote
        /// Durations and numbers in rows.
        public static let rowDetail = Font.subheadline.monospacedDigit()
        /// Labels of action buttons.
        public static let button = Font.headline
        /// Labels of compact buttons (chips, small pills, menus on pages).
        public static let buttonSmall = Font.subheadline.weight(.semibold)
        /// Icons in a circle button: the same weight as the button labels.
        public static let icon = Font.headline
        /// The hero's «+» (the TV app's is 19 pt across).
        public static let heroIcon = Font.system(.title2).weight(.semibold)
        /// Captions under tiles and footers.
        public static let caption = Font.footnote
        /// A «Продолжить» card's meta line over its art: «С1, Э2 · 48 мин» (the TV app's 13 pt, medium).
        public static let continueMeta = Font.footnote.weight(.medium)
        public static let captionStrong = Font.footnote.weight(.semibold)
        /// Secondary hints in forms and sheets.
        public static let callout = Font.callout
        /// The smallest secondary line (a cast member's role, a sheet subtitle).
        public static let small = Font.caption
        /// Version and build numbers.
        public static let mono = Font.caption2.monospaced()
        /// A value that changes under a finger (the balance card's «50 %»): body size, tabular digits.
        public static let liveValue = Font.body.monospacedDigit()
        /// The symbols at a slider's ends (the film and the voices, Control Center's volume icons).
        public static let sliderSymbol = Font.body
        /// Labels in the reader's and comic reader's chrome (page counter, chapter).
        public static let chromeLabel = Font.footnote.weight(.medium)
        /// The chevron after a shelf title that opens the whole list.
        public static let sectionChevron = Font.headline.weight(.bold)
        /// A placeholder glyph inside artwork or an error cell.
        public static let symbol = Font.title2
        /// The five reactions in their picker, and as they float up the edge.
        public static let reaction = Font.title2
        /// The big decorative symbol of an empty state or a placeholder
        /// (decoration, so a fixed size, like the system's ContentUnavailableView).
        public static let heroSymbol = Font.system(size: 44, weight: .light)
        /// The play / pause glyph in the middle of a live picture (the system player's).
        public static let transportSymbol = Font.system(size: 30, weight: .semibold)
        /// Now Playing transport: previous / next and the large play / pause (Apple Music).
        public static let transportSkip = Font.system(size: 30)
        public static let transportPlay = Font.system(size: 43)
        /// An audiobook's transport at the size of Apple Podcasts.
        public static let bookSkip = Font.system(size: 28, weight: .medium)
        public static let bookPlay = Font.system(size: 42)
        /// How far a label in a fixed circle may shrink.
        public static let minimumScale: CGFloat = 0.7
        /// The numbers in the speed circles (Apple Podcasts).
        public static let speed = Font.footnote
        public static let speedChosen = Font.subheadline.weight(.medium)
        /// «1,3×»: four glyphs keep their margin inside the circle.
        public static let speedChosenLong = Font.caption.weight(.semibold)
        /// The running text of a transcript (Apple Podcasts sets it in a serif).
        public static let transcript = Font.system(.title3, design: .serif)
        /// «HD», «12+», «Lossless».
        public static let badge = Font.caption2.weight(.semibold)
        /// A logo-less channel's initials in its logo box (scaled down to fit a small box).
        public static let channelInitials = Font.footnote.weight(.semibold)
        /// A channel's number in the list and the guide: tabular digits, as a TV shows it.
        public static let channelNumber = Font.title3.weight(.semibold).monospacedDigit()
        /// The guide's narrow channel column (iPhone upright).
        public static let channelNumberSmall = Font.subheadline.weight(.semibold).monospacedDigit()
        /// «до 21:40», the guide's ruler: small tabular digits.
        public static let smallDigits = Font.caption.monospacedDigit()
        /// A held book timeline: its times, and the callout's title and time.
        public static let heldDigits = Font.footnote.weight(.semibold).monospacedDigit()
        public static let calloutTitle = Font.caption.weight(.semibold)
        public static let calloutTime = Font.body.weight(.bold).monospacedDigit()
        /// A programme block's title in the guide.
        public static let guideTitle = Font.footnote.weight(.semibold)
        /// The reader's text-size capsule: the small «A−» and the large «A+» (Apple Books').
        public static let textSizeSmaller = Font.system(size: 15, weight: .semibold)
        public static let textSizeLarger = Font.system(size: 21, weight: .semibold)
        /// «Aa» on a reader theme card, in the theme's weight (fixed size: the cards are).
        public static func themeAa(_ weight: Font.Weight) -> Font { .system(size: 26, weight: weight) }
        /// «Aa» of the serif theme.
        public static let themeAaSerif = Font.custom("Iowan Old Style", size: 26, relativeTo: .title).weight(.semibold)
    }

    /// Card and grid sizes. Shelves size their cards from the container's
    /// width (the TV app's lockups): as many cards of about the ideal width
    /// as fit, plus a peek of the next one, so a shelf reads as scrollable.
    public enum Card {
        /// The ideal widths per variant: compact width (iPhone) / regular (iPad, Mac).
        static func ideal(_ variant: CardView.Variant, regular: Bool) -> CGFloat {
            switch variant {
            case .poster: regular ? 180 : 150
            case .wide: regular ? 340 : 300
            case .square: regular ? 180 : 160
            }
        }

        /// How much of the next card shows at the shelf's trailing edge.
        static let peek: CGFloat = 0.25

        /// The width of a shelf card in a container `length` wide (content margins already out).
        static func width(_ variant: CardView.Variant, in length: CGFloat, regular: Bool) -> CGFloat {
            let spacing = Tokens.Spacing.s4, ideal = ideal(variant, regular: regular)
            let n = max(1, ((length + spacing - peek * ideal) / (ideal + spacing)).rounded())
            return max(1, (length - n * spacing) / (n + peek))
        }

        /// Grid columns: posters (films, books), squares (albums, audiobooks)
        /// and the smaller volumes of a comic series.
        public static let posterGrid: ClosedRange<CGFloat> = 140...200
        public static let squareGrid: ClosedRange<CGFloat> = 150...210
        public static let volumeGrid: ClosedRange<CGFloat> = 110...160
        /// Category tiles on the search page.
        public static let tileGrid: CGFloat = 150
        /// A search card with its own button: one across on a phone, more where there is room.
        public static let actionWidth: ClosedRange<CGFloat> = 280...420
        /// The cover beside a search card's words (a book's 2:3, an album's
        /// square), narrower than a shelf card so the words keep most of the card.
        public static let actionCover: CGFloat = 96

        static func columns(_ range: ClosedRange<CGFloat>, spacing: CGFloat = Tokens.Spacing.s4) -> [GridItem] {
            [GridItem(.adaptive(minimum: range.lowerBound, maximum: range.upperBound), spacing: spacing, alignment: .top)]
        }

        /// A phone's episode card: this share of the screen's width (the TV app's
        /// 240 pt of 393, the next card peeking), never narrower than `episodeCardMin`.
        public static let episodeCardShare: CGFloat = 0.62
        /// An iPad's or a Mac's: the TV app's card measures 21.8 % of the screen's width with a gap
        /// of 1.7 % (4.3 cards across in landscape), never narrower than `episodeCardMin`.
        public static let episodeCardShareWide: CGFloat = 0.218
        public static let episodeCardMin: CGFloat = 232

        /// The width of an episode card in a carousel `length` wide.
        static func episodeCardWidth(in length: CGFloat, regular: Bool) -> CGFloat {
            max(episodeCardMin, (length * (regular ? episodeCardShareWide : episodeCardShare)).rounded())
        }

        /// The gap between two cards: 12 pt on a phone, the TV app's 1.7 % (20 pt of 1194) where it is wider.
        static func episodeCardGap(regular: Bool) -> CGFloat { regular ? Tokens.Spacing.s5 : Tokens.Spacing.s3 }

        /// A «Продолжить» card (the TV app's on an iPad, 261 × 181 pt): its art is a little taller than 16:9.
        public static let continueRatio: CGFloat = 1.44
        /// Its title logo over the art's bottom left: at most this share of the card's width and height.
        public static let continueLogoWidthShare: CGFloat = 0.6
        public static let continueLogoHeightShare: CGFloat = 0.3
        /// The meta line «▶ ▬── С1, Э2 · 48 мин … ↓ •••»: 14 pt from the card's sides, its middle 19 pt
        /// above the bottom (10 pt under a line of the meta's text), 6 pt between ▶, the bar and the words.
        public static let continueMetaInset: CGFloat = 14
        public static let continueMetaBottom: CGFloat = 10
        public static let continueMetaGap: CGFloat = 6
        /// The saved-for-offline ↓ in a circle, and the gap between it and the «•••».
        public static let continueSavedGlyph: CGFloat = 12
        public static let continueSavedGap: CGFloat = 14
        /// The «•••»: the width its three dots take (its 44-pt target is centred on them).
        public static let continueMoreDots: CGFloat = 19
        /// The scrim under the words: clear down to this share of the card's height, then darker to the bottom.
        public static let continueScrimStart: CGFloat = 0.4
        public static let continueScrimMid: CGFloat = 0.75

        /// Cast and crew: the round photo and the column it sits in.
        public static let castPhoto: CGFloat = 84
        public static let castWidth: CGFloat = 96
        /// Search category tiles.
        public static let tileHeight: CGFloat = 104
        /// «Поиск»'s category tiles (the TV app's): tall, width to height.
        public static let categoryRatio: CGFloat = 0.68
        /// The widest a title logo gets on the hero.
        public static let logoWidth: CGFloat = 360
        /// How tall a title logo gets: on the Home hero, and on an item page's header.
        public static let logoHeight: CGFloat = 96
        public static let logoHeightPage: CGFloat = 110
        /// Colour swatches in the component catalogue.
        public static let swatchGrid: CGFloat = 72

        /// The Home hero and an item page's header: at least this tall, else this share of the screen.
        public static let heroMinHeight: CGFloat = 440
        public static let heroScreenShare: CGFloat = 0.72
        /// A phone's hero: taller, most of the screen (the TV app's).
        public static let heroScreenSharePhone: CGFloat = 0.8
        public static let headerMinHeight: CGFloat = 420
        public static let headerScreenShare: CGFloat = 0.62
    }

    /// SF Symbols whose look depends on the OS's symbol set.
    public nonisolated enum Symbols {
        /// The outlined smiling face (the together capsule's reactions), drawn like the outlined microphone and speaker.
        /// From the 2026 symbols (iOS / macOS 27) `face.smiling` carries a filled disc layer under its features, which
        /// the monochrome rendering paints solid, and the outline (ring + features) is `face.smiling.inverse`; before,
        /// `face.smiling` was the outline and `.inverse` the filled one.
        public static var reactions: String {
            if #available(iOS 27, macOS 27, *) { "face.smiling.inverse" } else { "face.smiling" }
        }
    }

    /// Control metrics (HIG: 44 pt minimum hit target).
    public enum Control {
        /// The minimum hit target.
        public static let minHit: CGFloat = 44
        /// Text fields and the rows beside them (the system large control's height).
        public static let height: CGFloat = 50
        /// A small drawn control inside a 44-pt target (the queue's handle,
        /// the snapshot stand-in of a segmented track).
        public static let chipHeight: CGFloat = 36
        /// A tile's label area inside the system glass button's own padding.
        public static let tileContentHeight: CGFloat = 52
        /// Row thumbnails (track covers, the mini player's art).
        public static let thumb: CGFloat = 40
        /// A circle button's glyph box (and the save ring); the tile's larger one.
        public static let iconGlyph: CGFloat = 22
        public static let iconGlyphLarge: CGFloat = 26
        /// A page action's label of two lines («Смотреть» over what it starts): with the system regular glass
        /// around it the pill is as tall as the large one-line pill and the circles beside it.
        public static let twoLineLabelHeight: CGFloat = 38
        /// The reading width of text-heavy pages on iPad and Mac.
        public static let readableWidth: CGFloat = 960
        /// The widest a paragraph gets (a comfortable line length).
        public static let textWidth: CGFloat = 640
        /// The list of a title's offers.
        public static let offerListWidth: CGFloat = 520
        /// What a long name leaves of the line for an offer's source.
        public static let offerEndMin: CGFloat = 72
        /// The narrowest a popover menu gets.
        public static let menuWidth: CGFloat = 260
        /// A two-line row's space above and below its lines (a title over a detail, as iOS
        /// Settings' subtitle cells): 11 pt, so the pair does not touch the separators.
        public static let rowVerticalInset: CGFloat = 11
        /// The series page's downloads popover (Safari's download list is about as wide).
        public static let downloadsPanelWidth: CGFloat = 400
        /// The widest an empty state's text gets.
        public static let emptyStateWidth: CGFloat = 480
        /// The widest a sheet's content gets.
        public static let sheetWidth: CGFloat = 560
        /// A sheet's grabber and inline bar above its content (`fittedSheet`).
        public static let sheetBarHeight: CGFloat = 60
        /// The widest the sign-in forms get («Адрес сервера», the password).
        public static let formWidth: CGFloat = 440
        /// «Кто смотрит?» avatars: iPhone / iPad and Mac.
        public static let avatarCompact: CGFloat = 96
        public static let avatarRegular: CGFloat = 132
        /// «Семья»: a profile's face in the line under the actions and in the list's rows,
        /// and the gap between the face and its progress ring.
        public static let familyFace: CGFloat = 28
        public static let familyFaceRow: CGFloat = 40
        public static let familyRingGap: CGFloat = 2
        /// Avatars in the profile menu's first row (a native menu row's image,
        /// as an account menu on iOS 26 shows it) and on the toolbar's account button.
        public static let avatarMenu: CGFloat = 30
        public static let avatarToolbar: CGFloat = 32
        /// The episode save button's glyph inside its compact circle.
        public static let miniGlyphScale: CGFloat = 0.8
        /// What that glyph takes beside an episode card's time (its box scaled down): the most the footer's
        /// status leaf adds to the footer's height, and the least the footer is (`EpisodeCard`).
        public static let miniGlyph: CGFloat = iconGlyph * miniGlyphScale
        /// The brand mark above the sign-in forms.
        public static let logoSize: CGFloat = 36
        /// A phone's hero copy fades out between these distances from the screen's top (under
        /// the bar's title, buttons and the clock it would collide with them).
        public static let heroFadeEnd: CGFloat = 96
        public static let heroFadeRange: CGFloat = 120
        /// The hero's «Смотреть» pill beside its round «+» (the TV app's, measured on the
        /// owner's iPhone screenshot: the pill 160 × 48 pt, the circle 48 pt): the label
        /// box inside the system glass (`ControlSize.hero`) that makes them so.
        public static let heroLabelHeight: CGFloat = 34
        public static let heroLabelWidth: CGFloat = 136
        /// The least a title page's pill needs beside its circles («Смотреть» with its icon, and a short second line).
        public static let mainPillWidth: CGFloat = 148
        /// The widest a row of action buttons gets.
        public static let actionRowMaxWidth: CGFloat = 420
        /// The narrowest a sheet's content gets (a Mac sheet, an iPad form).
        public static let sheetMinWidth: CGFloat = 360
        /// The shortest a Mac sheet with a list gets.
        public static let sheetMinHeight: CGFloat = 420
        /// The Mac's reader settings popover.
        public static let popoverWidth: CGFloat = 400
        public static let popoverHeight: CGFloat = 520
        /// A loading spinner's area before the first page of a list.
        public static let loadingHeight: CGFloat = 300
        /// A row in the reader chrome's menus and settings.
        public static let rowHeight: CGFloat = 48
        /// The reader's theme swatch.
        public static let swatchHeight: CGFloat = 78
        /// A vertical divider between two small buttons.
        public static let dividerHeight: CGFloat = 24
        /// A «Календарь» row's picture (16:9).
        public static let calendarThumb: CGFloat = 96
        /// The widest an inline progress bar gets.
        public static let progressWidth: CGFloat = 220
        /// Progress tracks: the comic scrubber, the mini player's line.
        public static let trackHeight: CGFloat = 3
        /// The full audio player's timeline (Apple Podcasts), and while held.
        public static let audioTrack: CGFloat = 7
        public static let audioTrackHeld: CGFloat = 16
        /// The video player's timeline: the Apple TV app's 8 pt (24 px on a 3x
        /// iPhone), a full capsule; a little thicker under the finger.
        public static let videoTrack: CGFloat = 8
        public static let videoTrackHeld: CGFloat = 12
        /// How far a held book timeline grows at each end (Apple Podcasts).
        public static let trackHeldGrow: CGFloat = 8
        /// The callout over a held timeline: its narrowest, its pointer, how
        /// far it may pass the timeline's ends and its gap above the bar.
        public static let calloutMinWidth: CGFloat = 72
        public static let calloutTailWidth: CGFloat = 26
        public static let calloutTailHeight: CGFloat = 10
        public static let calloutOutset: CGFloat = 16
        public static let calloutGap: CGFloat = 6
        /// The filled circle behind the open tool of the full player's bottom row.
        public static let toolCircle: CGFloat = 38
        public static let bookPlayBox: CGFloat = 60
        /// The music player's play / pause box.
        public static let playBox: CGFloat = 88
        /// The AirPlay glyph is drawn smaller than the symbols beside it: this evens them out.
        public static let routeGlyphScale: CGFloat = 1.2
        /// The speed popover (Apple Podcasts): 276 pt wide.
        public static let speedCircle: CGFloat = 28
        public static let speedCircleChosen: CGFloat = 34
        public static let speedSlot: CGFloat = 42
        /// Six slots.
        public static let speedPageWidth: CGFloat = 252
        /// A title page's play capsule (the label's least width) and its bar.
        public static let playCapsule: CGFloat = 150
        public static let miniTrack: CGFloat = 70
        /// The bar of an episode card's footer (the TV app's «▶ ▬── 37m»).
        public static let miniTrackShort: CGFloat = 26
        /// An audiobook's cover on a phone (Apple Podcasts' show art).
        public static let pageArt: CGFloat = 200
        /// A music page's art on a phone.
        public static let headerArt: CGFloat = 270
        /// The grabber's row on the full player.
        public static let grabberRow: CGFloat = 16
        /// The chapter capsule over the transcript, and a row of its card.
        public static let chapterCapsule: CGFloat = 44
        public static let cardRow: CGFloat = 41
        /// A paused cover's share of its playing size (Apple Podcasts / Music).
        public static let pausedCover: CGFloat = 0.73
        /// The music player's pause glyph against its play glyph (Apple Music).
        public static let pauseScale: CGFloat = 1.12
        public static let miniProgressHeight: CGFloat = 2
        /// The now-playing equalizer in a track row: bar width, the glyph's box.
        public static let equalizerBar: CGFloat = 3
        public static let equalizerWidth: CGFloat = 16
        public static let equalizerHeight: CGFloat = 14
        /// The hero's page dots (the current one is a pill).
        public static let pageDot: CGFloat = 7
        public static let pageDotCurrent: CGFloat = 22
        public static let pageDotsHeight: CGFloat = 28
        /// A small round marker (the lyrics colour dot).
        public static let dot: CGFloat = 12
        /// The «watched» eye in the middle of a card's artwork: a quarter of the tile's width,
        /// 28 to 52 pt (it reads on a big card and does not smother a small one).
        public static let watchedMarkShare: CGFloat = 0.24
        public static let watchedMarkMin: CGFloat = 28
        public static let watchedMarkMax: CGFloat = 52
        /// The eye's width inside that disc.
        public static let watchedMarkGlyph: CGFloat = 0.52
        /// The player's centred panels (errors, Screen Time) and the Now Playing column.
        public static let panelWidth: CGFloat = 420
        /// Now Playing's queue / lyrics column beside the art on iPad and Mac.
        public static let sidePanelWidth: CGFloat = 520
        /// The largest Now Playing artwork.
        public static let artworkMax: CGFloat = 640
        /// The covers beside a book's page: stacked (a phone upright) and in the side column.
        public static let bookCoverCompact: CGFloat = 180
        public static let bookCoverWide: CGFloat = 240
        /// The art beside an album's or artist's header on a wide screen.
        public static let headerArtWide: CGFloat = 260
        /// A playlist's cover in «Добавить в плейлист».
        public static let pickerCover: CGFloat = 48
        /// A saved title's art on «На этом устройстве», and the smaller one of a save in progress.
        public static let downloadArt: CGFloat = 60
        public static let activeDownloadArt: CGFloat = 36
        /// One level of a book's contents.
        public static let tocIndent: CGFloat = 18
        /// A CarPlay tab's glyph.
        public static let carTabGlyph: CGFloat = 24
        /// The corner of a cover and of its placeholder in the car, as a share of the width.
        public nonisolated static let carCoverCorner: CGFloat = 0.08
        /// A glyph's share of its square in the car: alone, and on a cover's placeholder.
        public static let carSymbolShare: CGFloat = 0.55
        public static let carPlaceholderSymbolShare: CGFloat = 0.4
        /// The least of a programme's block that a sticky label keeps in the guide.
        public static let guideStickyLabel: CGFloat = 56
        /// The room of the reader's round «✕» over a PDF page.
        public static let readerCloseRoom: CGFloat = 48
        /// The bar (and, on a phone, the grabber) above the reader's settings panel; that panel's sheet before
        /// it is measured.
        public static let readerSettingsBar: CGFloat = 60
        public static let readerSettingsBarInline: CGFloat = 16
        public static let readerSettingsHeight: CGFloat = 420
        /// The menu over selected text: how near the screen's sides its middle comes, and how low a selection
        /// must be for it to stand above.
        public static let textMenuInset: CGFloat = 170
        public static let textMenuAbove: CGFloat = 120
        /// The small cover in Now Playing's lyrics and queue header.
        public static let smallCover: CGFloat = 56
        /// The same in the music player (Apple Music).
        public static let musicHeaderCover: CGFloat = 72
        /// A queued song's cover, and the queue's shuffle and repeat capsules.
        public static let queueCover: CGFloat = 48
        /// The width of a queued song's drag handle.
        public static let dragHandle: CGFloat = 28
        public static let modeCapsule: CGFloat = 38
        public static let modeGap: CGFloat = 13
        /// Lists that would be too wide on iPad and Mac (Downloads, the offline home).
        public static let listWidth: CGFloat = 760
        /// «Смотреть вместе»: a profile's face in the invitation's row, the blue check on it, and the face in the
        /// waiting card.
        public static let inviteFace: CGFloat = 56
        public static let inviteCheck: CGFloat = 22
        public static let waitFace: CGFloat = 48
        /// The invitation row's tiles: a face and its name under it, one pitch for all in a row: at least 72 (five fit
        /// a 402-pt phone), widened up to 88 when the row has room (a short family's names at full size).
        public static let inviteColumn: CGFloat = 72
        public static let inviteColumnWide: CGFloat = 88
        /// The banner and the waiting card at their widest (iPad, Mac).
        public static let togetherCardWidth: CGFloat = 420
        public static let togetherBannerWidth: CGFloat = 640
        /// The reaction picker's slot for one emoji (a hit area 36 × 44 pt).
        public static let togetherTile: CGFloat = 36
        /// The together capsule (the approved mock FixA): 36-pt faces 6 pt apart, a 22-pt divider with 10 pt on
        /// each side, then the 44-pt glass buttons; the capsule's inset around them is `capsuleInset` (4 pt: the
        /// capsule is 52 tall), the faces start `capsuleLead` (8 pt) from its leading end.
        public static let togetherFace: CGFloat = 36
        public static let togetherFaceGap: CGFloat = 6
        /// The faces on a narrow capsule overlap by this much; «+N» shrinks at most this far in its circle.
        public static let togetherFaceOverlap: CGFloat = 10
        public static let togetherMoreMinScale: CGFloat = 0.5
        public static let togetherDivider: CGFloat = 22
        public static let togetherDividerGap: CGFloat = 10
        public static let capsuleInset: CGFloat = 4
        public static let capsuleLead: CGFloat = 8
        /// The label box of a `capsuleButtonStyle` circle: the system regular glass circle pads it to 44 pt.
        public static let capsuleGlyphBox: CGFloat = 30
        /// Where the system slider's thumb stops at 0 and at 1: its centre, half the iOS 26 thumb (37 pt) in from the
        /// track's ends (measured on the iOS 27 simulator: the system's own tick dots at 18 and W − 19).
        public static let sliderTickInset: CGFloat = 18.5
        /// A stop's mark across a slider's track (the «Размер текста» slider's in iOS Settings): 2 × 12 pt, corners 1.
        public static let sliderTickWidth: CGFloat = 2
        public static let sliderTickHeight: CGFloat = 12
        public static let sliderTickRadius: CGFloat = 1
        /// The balance card under the capsule: its top inset and the gap above the slider (14 pt, the mock's).
        public static let balanceCardTop: CGFloat = 14
        /// The bars beside «говорит»: how wide each is, and the tallest.
        public static let levelBarWidth: CGFloat = 2.5
        public static let levelBarHeight: CGFloat = 14
        /// The widest a comic page gets in a scroll layout.
        public static let pageWidth: CGFloat = 900
        /// A channel's uploaded logo: a neutral 3:2 rounded box this tall in
        /// the list's rows and the guide's column, the live strip, the banner.
        public static let channelLogo: CGFloat = 24
        public static let channelLogoSmall: CGFloat = 18
        public static let channelLogoBanner: CGFloat = 30
        /// The logo leading a channel list row (after the number): the row's monogram place.
        public static let channelLogoRow: CGFloat = 32
        /// The number column of the channel list (three digits at title3).
        public static let channelNumberWidth: CGFloat = 36
        /// The programme still of a channel row: iPhone / iPad and Mac.
        public static let channelStill: CGFloat = 88
        public static let channelStillWide: CGFloat = 128
        /// The progress beside «до 21:40».
        public static let channelProgressWidth: CGFloat = 160
        public static let thinProgress: CGFloat = 3
        /// «Телегид»: the channel column (iPhone upright / wider), a row,
        /// the ruler, how wide a minute is.
        public static let guideColumn: CGFloat = 260
        public static let guideRow: CGFloat = 64
        /// The phone's guide: a channel column with the logo and a two-line name, a taller row.
        public static let guideColumnPhone: CGFloat = 124
        public static let guideRowPhone: CGFloat = 72
        /// A programme block narrower than this (or with less of it on screen) shows no words:
        /// «Pla…» / «S1 E…» slivers said nothing.
        public static let guideBlockText: CGFloat = 84
        public static let guideRuler: CGFloat = 32
        /// The guide follows the text size up to this; its column grows at most by the factor below.
        public static let guideTypeLimit = DynamicTypeSize.xxxLarge
        public static let guideColumnScaleLimit: CGFloat = 1.35
        public static let guideMinuteNarrow: CGFloat = 4
        public static let guideMinute: CGFloat = 6
        /// The widest a minute gets (short programmes), the width a median
        /// programme aims for, the least room between two ruler times.
        public static let guideMinuteMax: CGFloat = 30
        public static let guideBlockIdeal: CGFloat = 150
        public static let guideTickMin: CGFloat = 110
        /// The programme sheet's still.
        public static let programStill: CGFloat = 560
        public static let programStillCompact: CGFloat = 144
        /// A Mac window's title bar (its close / minimise / zoom buttons), which full-screen players keep clear of.
        public static let titlebarHeight: CGFloat = 28
        /// The picture of a channel row in the iPhone's «ТВ» list.
        /// The play / pause circle in the middle of a live picture.
        public static let transportButton: CGFloat = 72
        /// The live player's channel banner at its widest (iPad, Mac).
        public static let liveBannerWidth: CGFloat = 640
        /// The live player's bottom scrim, under the banner.
        public static let liveScrimBanner: CGFloat = 300
        /// The live player's channel guide at the leading side (a phone on its side, iPad, Mac).
        public static let liveSideGuideWidth: CGFloat = 360
        /// How far a vertical swipe over the live picture goes before it switches the channel.
        public static let zapSwipe: CGFloat = 80
        /// A player pulled down this far is at its smallest (it closes past `NowPlayingDismiss.distance`).
        public static let playerDismissTravel: CGFloat = 400
        /// How small the video gets there.
        public static let playerDismissScale: CGFloat = 0.85
        /// The video player's play / pause circle, and −10 / +10: one step smaller on both sides.
        public static let videoPlay: CGFloat = 84
        public static let videoSeek: CGFloat = 64
        /// The open volume track; beside ✕ on the narrowest phone (375 pt), with the PiP and AirPlay capsule covered.
        public static let videoVolume: CGFloat = 180
        public static let videoVolumeCompact: CGFloat = 120
        /// The inline timeline never gets narrower than this (else the times go under it).
        public static let videoInlineBar: CGFloat = 160
        /// A scrub preview's frame.
        public static let trickplayWidth: CGFloat = 176
        /// How high the subtitles stand over the controls before their panel is measured: about its height at
        /// the default text size, without and with the pills.
        public static let subtitleLift: CGFloat = 116
        public static let subtitleLiftPills: CGFloat = 168
        /// Video scrims behind the top and bottom chrome.
        public static let scrimTop: CGFloat = 160
        public static let scrimBottom: CGFloat = 200
    }

    /// Animation durations (seconds); every animation is also gated on Reduce Motion.
    public enum Duration {
        /// A pressed or held control, the volume level.
        public static let instant = 0.15
        /// Play / pause glyphs, a spinner, the reader's scrubber.
        public static let quick = 0.2
        /// Chrome showing or hiding, a press springing back, a settle.
        public static let brisk = 0.25
        /// The mini player, Now Playing, a hero page tap, a menu.
        public static let standard = 0.3
        /// Now Playing's card, a selector's choice.
        public static let sheet = 0.35
        /// Now Playing's artwork growing on play.
        public static let cover = 0.45
        /// Lyrics fading and scrolling to the current line.
        public static let fade = 0.5
        public static let scroll = 0.55
        /// Artwork colours cross-fading behind the player.
        public static let artwork = 0.6
        /// The hero carousel turning a page by itself.
        public static let heroPage = 0.8
        /// After a scroll the transcript starts to follow the voice again.
        public static let followAgain = 5.0
    }

    public enum Opacity {
        /// A system glyph held as quiet as the ones beside it (AirPlay in the music player).
        public static let quietGlyph = 0.75
        /// A disabled control.
        public static let disabled = 0.45
        /// The small second line inside a button, against its words.
        public static let buttonDetail = 0.65
        /// A pressed glass button.
        public static let pressed = 0.7
        /// A programme that is over, in the guide.
        public static let past = 0.45
        /// The glyph on a section tile, a little quieter than its name.
        public static let tileGlyph = 0.85
        /// An episode tile the library does not have (aired, not downloaded).
        public static let notInLibrary = 0.6
        /// The artwork of a watched card or episode tile (the TV apps' dimmed
        /// card); its «eye» mark stays at full strength.
        public static let watched = 0.5
        /// The scale of a pressed card or button.
        public static let pressedScale = 0.97
    }

    /// The artwork placeholder: a calm two-tone gradient whose hue comes from
    /// the title (web Card.tsx fallbackStyle), so a title keeps its colour.
    /// hue = (h·31 + utf16 unit, over the UTF-16 units, UInt32 wrapping) mod 360;
    /// top HSB(hue, 0.44, 0.36) → bottom-trailing HSB(hue + 40, 0.60, 0.16).
    public enum Placeholder {
        public static func hue(_ seed: String) -> Double {
            var h: UInt32 = 0
            for u in seed.utf16 { h = h &* 31 &+ UInt32(u) }
            return Double(h % 360)
        }

        public static func gradient(_ seed: String) -> LinearGradient {
            let hue = hue(seed)
            return LinearGradient(colors: [Color(hue: hue / 360, saturation: 0.44, brightness: 0.36),
                                           Color(hue: (hue + 40).truncatingRemainder(dividingBy: 360) / 360, saturation: 0.6, brightness: 0.16)],
                                  startPoint: .top, endPoint: .bottomTrailing)
        }
    }

    /// Profile avatar gradients grad-1 … grad-8 (`linear-gradient(145deg, a, b)`).
    public enum Gradients {
        public static let grad1 = make(0x5E5CE6, 0xBF5AF2)
        public static let grad2 = make(0x0A84FF, 0x64D2FF)
        public static let grad3 = make(0xFF375F, 0xFF9F0A)
        public static let grad4 = make(0x30D158, 0x00C7BE)
        public static let grad5 = make(0xFF9F0A, 0xFFD60A)
        public static let grad6 = make(0xBF5AF2, 0xFF375F)
        public static let grad7 = make(0x00C7BE, 0x0A84FF)
        public static let grad8 = make(0x8E8E93, 0x48484A)

        static let all = [grad1, grad2, grad3, grad4, grad5, grad6, grad7, grad8]

        /// A channel's generated tile (no logo): grad-<tone>, tone = h % 7 + 1
        /// (never the grey grad-8), h over the Unicode code points of the
        /// name trimmed and lower-cased, h = h·31 + cp (UInt32, wrapping) —
        /// the web and Android pick the same, so a channel keeps its colour.
        public static func channelTone(_ name: String) -> Int {
            var h: UInt32 = 0
            for cp in name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: L10n.locale).unicodeScalars {
                h = h &* 31 &+ cp.value
            }
            return Int(h % 7) + 1
        }

        public static func channel(_ name: String) -> LinearGradient {
            all[channelTone(name) - 1]
        }

        /// «Поиск»'s section tiles (the web app's `--tile-*`): a white bold title sits on them, so every colour
        /// holds 3:1 against white — no orange, yellow, green, teal or cyan (1.4–2.1:1).
        public static let tileMovies = Pair(from: 0xFF375F, to: 0xFF453A)
        public static let tileSeries = Pair(from: 0x5E5CE6, to: 0xBF5AF2)
        public static let tileMusic = Pair(from: 0xBF5AF2, to: 0xFF375F)
        public static let tileBooks = Pair(from: 0x0A84FF, to: 0x5E5CE6)
        public static let tileAudiobooks = Pair(from: 0x3A1C8C, to: 0x9B2FC9)
        public static let tileComics = Pair(from: 0x8E8E93, to: 0x48484A)
        private static let tiles = [tileMovies, tileSeries, tileMusic, tileBooks, tileAudiobooks, tileComics]

        /// A genre's tile without artwork: one of the section tiles' colours, the same for a name each time.
        public static func category(_ name: String) -> Pair {
            tiles[(channelTone(name) - 1) % tiles.count]
        }

        /// The gradient for an avatar id (`grad-1` … `grad-8`); anything else is grad-8, like the web.
        public static func avatar(_ id: String) -> LinearGradient {
            guard id.hasPrefix("grad-"), let n = Int(id.dropFirst(5)), (1...8).contains(n) else { return grad8 }
            return all[n - 1]
        }

        /// A tile's two colours (24-bit RGB), top left to bottom right.
        public struct Pair: Equatable, Sendable {
            public let from: UInt32
            public let to: UInt32
            public var gradient: LinearGradient { Gradients.make(from, to) }
        }

        // CSS 145deg: from the top-left area towards the bottom-right.
        fileprivate static func make(_ a: UInt32, _ b: UInt32) -> LinearGradient {
            let rad = 145.0 * .pi / 180
            let dx = sin(rad) / 2, dy = -cos(rad) / 2
            return LinearGradient(colors: [Color(hex: a), Color(hex: b)],
                                  startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                                  endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: 1)
    }

    init(rgba r: Double, _ g: Double, _ b: Double, _ a: Double) {
        self.init(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }

    /// A colour whose opacity rises to `increased` with Increase Contrast.
    /// Nonisolated: SwiftUI resolves text colours off the main thread, and a
    /// provider closure formed in a main-actor context traps there.
    nonisolated init(rgba r: Double, _ g: Double, _ b: Double, _ a: Double, increased: Double) {
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: traits.accessibilityContrast == .high ? increased : a)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            let high: Set<NSAppearance.Name> = [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua]
            let match = appearance.bestMatch(from: [.darkAqua, .aqua] + Array(high))
            let increase = match.map(high.contains) ?? false
            return NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: increase ? increased : a)
        })
        #endif
    }
}
