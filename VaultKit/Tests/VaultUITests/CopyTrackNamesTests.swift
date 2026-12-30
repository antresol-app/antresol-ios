import AVFoundation
import Foundation
import Testing
@testable import VaultUI

/// A device copy names its voice-overs in each track's user data (`uiso/name`); AVFoundation's display
/// name is only the language. The fixture is a 2-second MP4 the way the server makes a copy (ffmpeg,
/// `-metadata:s:a:N title=… language=…`) with two silent AAC tracks. Nothing is played.
@MainActor @Suite struct CopyTrackNamesTests {
    private static var fixture: URL {
        Bundle.module.url(forResource: "Fixtures/copy-two-audio", withExtension: "mp4")!
    }

    @Test func namesComeFromTheTracksUserData() async throws {
        let asset = AVURLAsset(url: Self.fixture)
        let group = try #require(try await asset.loadMediaSelectionGroup(for: .audible))
        #expect(group.options.count == 2)
        let names = await AVPlayerEngine.describe(group.options).map(\.name)
        #expect(names == ["Многоголосый закадровый (студия «Северный ветер»)", "Оригинал"])
        // AVFoundation's own name says only the language
        #expect(!group.options[0].displayName.contains("Северный"))
        let langs = group.options.map { $0.extendedLanguageTag ?? $0.locale?.identifier ?? "" }
        #expect(langs.map { $0.prefix(2) } == ["ru", "en"])
    }

    @Test func rawBytesDecodeAsUTF8WithoutNULs() {
        #expect(CopyTrackNames.decode(Data("Студия «Кураж»\u{0}".utf8)) == "Студия «Кураж»")
        #expect(CopyTrackNames.decode(Data(" Original ".utf8)) == "Original")
        #expect(CopyTrackNames.decode(Data([0])) == nil)
        #expect(CopyTrackNames.decode(Data([0xFF, 0xFE, 0xFD])) == nil)
    }
}
