import Foundation
import Testing
@testable import VaultCore

@Suite struct VideoTimelineTests {
    @Test func timelineMultiPart() {
        let t = VideoTimeline(parts: [3_600_000, 1_800_000])
        #expect(t.total == 5400)
        let at = t.locate(4000)
        #expect(at.part == 1)
        #expect(at.offset == 400)
        #expect(t.locate(100).part == 0)
        #expect(t.locate(100).offset == 100)
        #expect(t.locate(3600).part == 1)
        #expect(t.locate(3600).offset == 0)
        #expect(t.locate(-5).offset == 0)
        #expect(t.absolute(part: 1, offset: 400) == 4000)
        #expect(t.absolute(part: 0, offset: 12) == 12)
    }

    @Test func resumeRule() {
        let t = VideoTimeline(parts: [7_200_000])
        #expect(t.resumeSec(progress: 5.0 / 7200) == 0)
        #expect(t.resumeSec(progress: 0.95) == 0)
        #expect(t.resumeSec(progress: 0.92) == 0)
        #expect(t.resumeSec(progress: 0.5) == 3600)
        #expect(t.resumeSec(progress: 0) == 0)
        #expect(VideoTimeline(parts: []).resumeSec(progress: 0.5) == 0)
    }

    @Test func playbackPartsLatinAndCyrillic() {
        func file(_ id: Int64, _ name: String) -> MediaFile { MediaFile(id: id, name: name, size: 1) }
        #expect(PlaybackParts.partNumber("Film - cd2.mkv") == 2)
        #expect(PlaybackParts.partNumber("Film.Part.1.avi") == 1)
        #expect(PlaybackParts.partNumber("Фильм - часть 2.mkv") == 2)
        #expect(PlaybackParts.partNumber("Фильм ЧАСТЬ_3.mkv") == 3)
        #expect(PlaybackParts.partNumber("Фильм (диск 1).mkv") == 1)
        #expect(PlaybackParts.partNumber("Film 2012.mkv") == 0)
        #expect(PlaybackParts.partNumber("Счастье 2.mkv") == 0)

        let parts = PlaybackParts.select([file(2, "Фильм часть 2.mkv"), file(1, "Фильм часть 1.mkv")])
        #expect(parts.map(\.id) == [1, 2])
        let versions = [file(1, "Film 1080p.mkv"), file(2, "Film 720p.mkv")]
        #expect(PlaybackParts.select(versions).map(\.id) == [1])
        #expect(PlaybackParts.select(versions, chosenId: 2).map(\.id) == [2])
        #expect(PlaybackParts.select([]).isEmpty)
        // the same part number twice: alternative versions
        #expect(PlaybackParts.select([file(1, "a cd1.mkv"), file(2, "b cd1.mkv")]).map(\.id) == [1])
    }

    @Test func timelineFromFiles() {
        let files = [MediaFile(id: 2, name: "x cd2.mkv", size: 1, durationMs: 1_800_000),
                     MediaFile(id: 1, name: "x cd1.mkv", size: 1, durationMs: 3_600_000)]
        let t = VideoTimeline(files: PlaybackParts.select(files))
        #expect(t.parts == [3_600_000, 1_800_000])
    }
}
