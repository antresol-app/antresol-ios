import Testing
@testable import VaultUI

/// The audio and subtitles words of the server's badges become icons (web ui/Badge.tsx).
@MainActor
struct BadgeLabelTests {
    @Test func audioAndSubtitlesBecomeIcons() {
        #expect(BadgeLabel("Audio RU EN") == BadgeLabel(symbol: "speaker.wave.2", rest: "RU EN"))
        #expect(BadgeLabel("Звук RU EN") == BadgeLabel(symbol: "speaker.wave.2", rest: "RU EN"))
        #expect(BadgeLabel("Subtitles RU EN") == BadgeLabel(symbol: "captions.bubble", rest: "RU EN"))
        #expect(BadgeLabel("Субтитры: RU") == BadgeLabel(symbol: "captions.bubble", rest: "RU"))
        #expect(BadgeLabel("Субтитры") == BadgeLabel(symbol: "captions.bubble", rest: L10n.subtitlesHeading))
        #expect(BadgeLabel("Subtitles") == BadgeLabel(symbol: "captions.bubble", rest: L10n.subtitlesHeading))
        #expect(BadgeLabel("Audio") == BadgeLabel(symbol: "speaker.wave.2", rest: L10n.audioHeading))
    }

    @Test func otherBadgesStayText() {
        for text in ["18+", "HD", "Audiobook", "FLAC 24/96", "Звуковая дорожка"] {
            #expect(BadgeLabel(text) == BadgeLabel(symbol: nil, rest: text))
        }
    }
}
