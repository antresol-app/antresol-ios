import Foundation
import Synchronization
import Testing
@testable import VaultCore

@Suite struct ChannelsTests {
    private func list() throws -> ChannelList {
        try APIClient.decoder.decode(ChannelList.self, from: try fixture("channels"))
    }

    private func at(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }

    private func channel(_ id: Int64, _ number: Int, _ category: String) -> Channel {
        Channel(id: id, number: number, name: "C\(id)", category: category)
    }

    @Test func decodeChannels() throws {
        let channels = try list().channels
        #expect(channels.count == 6)
        let first = try #require(channels.first)
        #expect(first.number == 1 && !first.name.isEmpty && !first.category.isEmpty)
        #expect(try list().lastChannel == 3)
        #expect(channels.filter(\.favorite).map(\.id) == [2, 5])
        #expect(first.now?.id == "1-1" && first.now?.kind == "movie" && first.now?.genres.isEmpty == false)
        // the programme on air knows its voices and subtitle languages; an older programme: unknown
        let six = try #require(channels.first { $0.id == 6 })
        #expect(six.now?.audio?.map(\.slot) == ["ru", "ru2", "en"])
        #expect(six.now?.audio?.first?.label == "Русский — LostFilm")
        #expect(six.now?.subtitles?.map(\.name) == ["Русские", "English"])
        #expect(six.next?.subtitles == [])
        #expect(first.now?.audio == nil)
        let now = try #require(first.now)
        #expect(now.end > now.start)
        #expect(now.backdrop?.hasPrefix("/api/images/") == true)
        #expect(first.next?.start == now.end)
        // an episode carries its subtitle, a film none
        #expect(channels.contains { $0.now?.subtitle != nil })
        #expect(first.now?.subtitle == nil)
    }

    @Test func decodeGuide() throws {
        let guide = try APIClient.decoder.decode(ChannelGuide.self, from: try fixture("channels-6-guide"))
        #expect(guide.channel.id == 6)
        #expect(guide.programs.count > 2)
        for (a, b) in zip(guide.programs, guide.programs.dropFirst()) { #expect(a.end <= b.start) }
        let first = guide.programs[0]
        let (now, next) = guide.onAir(at: first.start.addingTimeInterval(1))
        #expect(now == first && next == guide.programs[1])
        // a guide read later still knows what is on: the first one not over
        let later = guide.onAir(at: guide.programs[1].start.addingTimeInterval(1))
        #expect(later.now == guide.programs[1])
        #expect(guide.onAir(at: .distantFuture).now == nil)
    }

    @Test func missingFieldsAreNone() throws {
        let json = #"{"channels":[{"id":3,"number":7,"name":"X","category":"Y","logo":2,"now":{"itemId":1,"title":"T","subtitle":"","start":"2026-11-10T22:44:00Z","end":"2026-11-10T23:15:00.5Z","poster":""}}],"canManage":false}"#
        let c = try #require(try APIClient.decoder.decode(ChannelList.self, from: Data(json.utf8)).channels.first)
        #expect(c.now?.subtitle == nil && c.now?.poster == nil && c.now?.art == nil)
        #expect(c.next == nil)
        #expect(c.favorite == false && c.now?.genres == [] && c.now?.audio == nil && c.now?.external == false)
        let empty = try APIClient.decoder.decode(ChannelList.self, from: Data(#"{"channels":null}"#.utf8))
        #expect(empty.channels.isEmpty)
    }

    // An older server (no `categories`): the channels' own texts as groups,
    // by their lowest number, and «no category» for the ones in none.
    @Test func ownCategoriesInTheOrderOfTheirLowestNumber() {
        let list = [channel(1, 40, "Десятилетия"), channel(2, 10, "Жанры"), channel(3, 1, "Все"),
                    channel(4, 11, "Жанры"), channel(5, 100, "Сериалы"), channel(6, 2, "Десятилетия"), channel(7, 3, "")]
        let cats = Channels.categoryList(list, server: nil)
        #expect(cats.map(\.id) == ["group:Все", "group:Десятилетия", "group:Жанры", "group:Сериалы", Channels.noCategory])
        #expect(cats.map(\.count) == [1, 2, 2, 1, 1])
        #expect(Channels.filtered(list, .category(Channels.noCategory)).map(\.id) == [7])
        #expect(Channels.categoryList([], server: nil).isEmpty)
    }

    // The server's categories: its names and order (AI topics, sources,
    // groups), the counts the app has, a category nobody is in left out.
    @Test func serverCategories() throws {
        let json = #"""
        {"channels": [
          {"id": 1, "number": 1, "name": "One", "category": "Films", "categories": ["ai:news", "source:1", "group:Films"]},
          {"id": 2, "number": 2, "name": "Two", "category": "Films", "categories": ["ai:news", "ai:sport", "source:2", "group:Films"]},
          {"id": 3, "number": 3, "name": "Three", "category": ""}
        ], "categories": [
          {"id": "ai:news", "name": "Новости", "kind": "ai", "count": 2},
          {"id": "ai:sport", "name": "Спорт", "kind": "ai", "count": 1},
          {"id": "ai:kids", "name": "Детям", "kind": "ai", "count": 4},
          {"id": "source:1", "name": "Playlist A", "kind": "source", "count": 1},
          {"id": "group:Films", "name": "Films", "kind": "group", "count": 2}
        ]}
        """#
        let list = try APIClient.decoder.decode(ChannelList.self, from: Data(json.utf8))
        let cats = Channels.categoryList(list.channels, server: list.categories)
        #expect(cats.map(\.id) == ["ai:news", "ai:sport", "source:1", "group:Films"])
        #expect(cats.map(\.count) == [2, 1, 1, 2])
        #expect(Channels.filtered(list.channels, .category("ai:sport")).map(\.id) == [2])
        #expect(Channels.categoryName("ai:news", in: list.categories ?? []) == "Новости")
        #expect(Channels.categoryName("group:Kino", in: []) == "Kino")
        #expect(Channels.categoryName("ai:gone", in: []) == nil)
        let row = try APIClient.decoder.decode(ChannelEPG.self, from: Data(#"{"id": 2, "number": 2, "name": "Two", "categories": ["ai:sport"]}"#.utf8))
        #expect(ChannelFilter.category("ai:sport").admits(row.channel))
    }

    // The server's order (favourites first, each part by number) is kept;
    // the filters only hide channels, never reorder them.
    @Test func filtersKeepTheServerOrder() {
        var list = [channel(3, 1, "В"), channel(1, 40, "Д"), channel(2, 10, "Ж"), channel(4, 11, "Ж")]
        list[0].favorite = true
        list[1].favorite = true
        #expect(Channels.filtered(list, .all).map(\.number) == [1, 40, 10, 11])
        #expect(Channels.filtered(list, .favorites).map(\.number) == [1, 40])
        #expect(Channels.filtered(list, .category("group:Ж")).map(\.number) == [10, 11])
        #expect(Channels.filtered(list, .category("group:нет")).isEmpty)
    }

    // A star toggled in the app moves the channel as the server would order it.
    @Test func starReordersLikeTheServer() {
        func make(_ favs: Set<Int>) -> [Channel] {
            [1, 5, 10, 20, 30].map { n in
                var c = channel(Int64(n), n, "")
                c.favorite = favs.contains(n)
                return c
            }
        }
        // favourites first: 5 and 20 on top, then 1, 10, 30
        var list = [5, 20, 1, 10, 30].map { n in make([5, 20]).first { $0.number == n }! }
        // star 10: it joins the favourites by number
        list[list.firstIndex { $0.id == 10 }!].favorite = true
        list = Channels.reordered(list, moving: 10, favoritesFirst: true)
        #expect(list.map(\.number) == [5, 10, 20, 1, 30])
        // unstar 5: back among the rest by number
        list[list.firstIndex { $0.id == 5 }!].favorite = false
        list = Channels.reordered(list, moving: 5, favoritesFirst: true)
        #expect(list.map(\.number) == [10, 20, 1, 5, 30])
        // star the last one, unstar every favourite: the plain number order again
        list[list.firstIndex { $0.id == 30 }!].favorite = true
        list = Channels.reordered(list, moving: 30, favoritesFirst: true)
        #expect(list.map(\.number) == [10, 20, 30, 1, 5])
        for id: Int64 in [10, 20, 30] {
            list[list.firstIndex { $0.id == id }!].favorite = false
            list = Channels.reordered(list, moving: id, favoritesFirst: true)
        }
        #expect(list.map(\.number) == [1, 5, 10, 20, 30])
        // without favourites first nothing moves
        var plain = make([])
        plain[3].favorite = true
        #expect(Channels.reordered(plain, moving: 20, favoritesFirst: false).map(\.number) == [1, 5, 10, 20, 30])
    }

    @Test func listDecodesFavoritesFirstAndLogos() throws {
        let json = #"{"channels": [{"id": 2, "number": 2, "name": "Two", "favorite": true, "logoUrl": "/a.png", "logoAlt": "https://x/b.png", "logoAuto": true}, {"id": 1, "number": 1, "name": "One", "logoUrl": ""}], "favoritesFirst": true}"#
        let l = try APIClient.decoder.decode(ChannelList.self, from: Data(json.utf8))
        #expect(l.favoritesFirst == true)
        #expect(l.channels.map(\.id) == [2, 1])
        #expect(l.channels[0].logoAlt == "https://x/b.png" && l.channels[0].logoAuto)
        #expect(l.channels[1].logoUrl == nil && l.channels[1].logoAlt == nil && !l.channels[1].logoAuto)
        // an older server: no field
        #expect(try APIClient.decoder.decode(ChannelList.self, from: Data(#"{"channels": []}"#.utf8)).favoritesFirst == nil)
        // the prefs: on by default
        #expect(try APIClient.decoder.decode(ChannelPrefs.self, from: Data("{}".utf8)).favoritesFirst)
        #expect(try !APIClient.decoder.decode(ChannelPrefs.self, from: Data(#"{"favoritesFirst": false}"#.utf8)).favoritesFirst)
        // a guide row without a logo takes the list's, its fallback too
        let row = ChannelEPG(id: 2, number: 2, name: "Two")
        let w = ChannelEPGWindow(from: at(0), to: at(1), channels: [row]).withLogos(from: l.channels)
        #expect(w.channels[0].logoUrl == "/a.png" && w.channels[0].logoAlt == "https://x/b.png")
        #expect(w.channels[0].channel.logoAlt == "https://x/b.png")
    }

    @Test func initialsLeaveQualityMarksOut() {
        #expect(Channels.initials("Первый канал HD") == "ПК")
        #expect(Channels.initials("Discovery") == "D")
        #expect(Channels.initials("Кино +2 1080p") == "К")
        #expect(Channels.initials("СТС (Love)") == "СL")
        #expect(Channels.initials("  ") == "?")
    }

    @Test func epgDecodes() throws {
        let epg = try APIClient.decoder.decode(ChannelEPGWindow.self, from: try fixture("channels-epg"))
        #expect(epg.to > epg.from)
        #expect(epg.channels.map(\.number) == [1, 10, 11, 40, 50, 100])
        #expect(epg.channels.first { $0.id == 2 }?.favorite == true)
        let six = try #require(epg.channels.first { $0.id == 6 })
        #expect(six.programs.count > 10)
        #expect(six.channel.id == 6 && six.channel.number == 100)
    }

    // Channel up / down walks the list as it is shown (the server's order).
    @Test func neighbourWrapsInListOrder() {
        let list = [channel(8, 1, "b"), channel(9, 10, "a"), channel(7, 50, "a")]
        #expect(Channels.neighbour(of: 8, step: 1, in: list)?.id == 9)
        #expect(Channels.neighbour(of: 9, step: 1, in: list)?.id == 7)
        #expect(Channels.neighbour(of: 7, step: 1, in: list)?.id == 8)
        #expect(Channels.neighbour(of: 8, step: -1, in: list)?.id == 7)
        #expect(Channels.neighbour(of: 9, step: -1, in: list)?.id == 8)
        #expect(Channels.neighbour(of: 8, step: -4, in: list)?.id == 7)
        #expect(Channels.neighbour(of: 8, step: 1, in: [channel(8, 1, "b")]) == nil)
        #expect(Channels.neighbour(of: 99, step: 1, in: list) == nil)
        // favourites first: 50 (starred) then 1, 10
        let fav = [channel(7, 50, "a"), channel(8, 1, "b"), channel(9, 10, "a")]
        #expect(Channels.neighbour(of: 7, step: 1, in: fav)?.id == 8)
        #expect(Channels.neighbour(of: 7, step: -1, in: fav)?.id == 9)
    }

    @Test func programmeProgress() {
        let p = ChannelProgram(itemId: 1, title: "T", subtitle: "S1 E1", start: at(100), end: at(200))
        #expect(p.progress(at: at(50)) == 0)
        #expect(p.progress(at: at(125)) == 0.25)
        #expect(p.progress(at: at(300)) == 1)
        #expect(p.isOn(at: at(100)) && !p.isOn(at: at(200)))
        #expect(ChannelProgram(itemId: 1, title: "T", start: at(5), end: at(5)).progress(at: at(5)) == 0)
        #expect(p.fullTitle == "T · S1 E1")
    }

    // An exclusive category (the adult one): its channels only under it,
    // never in «Все», «Избранное» or another category; it goes last.
    @Test func exclusiveCategory() throws {
        let json = Data(#"""
        {"channels":[{"id":1,"number":1,"name":"News","category":"","categories":["ai:news"]},
                     {"id":2,"number":2,"name":"Night","category":"","favorite":true,"categories":["ai:adult","ai:movies"]},
                     {"id":3,"number":3,"name":"Films","category":"","favorite":true,"categories":["ai:movies"]}],
         "categories":[{"id":"ai:adult","name":"18+","kind":"ai","exclusive":true},{"id":"ai:news","name":"News","kind":"ai"},
                       {"id":"ai:movies","name":"Movies","kind":"ai"}]}
        """#.utf8)
        let list = try APIClient.decoder.decode(ChannelList.self, from: json)
        let ex = Channels.exclusiveIDs(list.categories)
        #expect(ex == ["ai:adult"])
        #expect(Channels.filtered(list.channels, .all, exclusive: ex).map(\.id) == [1, 3])
        #expect(Channels.filtered(list.channels, .favorites, exclusive: ex).map(\.id) == [3])
        #expect(Channels.filtered(list.channels, .category("ai:movies"), exclusive: ex).map(\.id) == [3])
        #expect(Channels.filtered(list.channels, .category("ai:adult"), exclusive: ex).map(\.id) == [2])
        let cats = Channels.categoryList(list.channels, server: list.categories)
        #expect(cats.map(\.id) == ["ai:news", "ai:movies", "ai:adult"])
        #expect(cats.map(\.count) == [1, 1, 1] && cats.last?.exclusive == true)
    }

    @Test func liveURL() async {
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://h:8420")!], probe: { _ in nil }), token: "tok")
        #expect(await api.liveURL(channelId: 4).absoluteString == "http://h:8420/api/channels/live/4/index.m3u8")
    }

    // «Качество» on our channels: `q` on the master (none for «Авто»).
    @Test func liveURLCarriesTheQuality() async {
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://h:8420")!], probe: { _ in nil }), token: "tok")
        let live = "http://h:8420/api/channels/live/4/index.m3u8"
        #expect(await api.liveURL(channelId: 4, quality: "720").absoluteString == live + "?q=720")
        #expect(await api.liveURL(channelId: 4, quality: "original").absoluteString == live + "?q=original")
        #expect(await api.liveURL(channelId: 4, quality: "auto").absoluteString == live)
        #expect(await api.liveURL(channelId: 4, quality: "bogus").absoluteString == live)
    }

    // An external stream's «Качество»: its master's sizes, tallest first.
    @Test func streamVariantsOfAMaster() {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2"
        360.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
        1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720
        720.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720
        720b.m3u8
        """
        let v = StreamVariants(master: master)
        #expect(v.sizes.map(\.label) == ["1080p", "720p", "360p"])
        #expect(v.offersChoice)
        #expect(v.size(forCap: nil) == nil)
        #expect(v.size(forCap: 720) == .init(width: 1280, height: 720))
        #expect(v.size(forCap: 480)?.height == 360)
        #expect(v.size(forCap: 240) == nil)
        // one size, no RESOLUTION, a media playlist: no section
        #expect(!StreamVariants(master: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=1280x720\na.m3u8\n").offersChoice)
        #expect(!StreamVariants(master: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\na.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2\nb.m3u8\n").offersChoice)
        #expect(!StreamVariants(master: "#EXTM3U\n#EXTINF:6,\nseg.ts\n").offersChoice)
    }

    // Live audio / subtitles: the profile's defaults, the viewer's slot over them.
    @Test func liveTrackDefaults() {
        let ru = ChannelTrack(slot: "ru", name: "Русский", label: "Русский — LostFilm", lang: "ru")
        let ru2 = ChannelTrack(slot: "ru2", name: "Русский 2", label: "Русский — Кубик в кубе", lang: "ru")
        let en = ChannelTrack(slot: "en", name: "English", label: "English", lang: "en")
        let orig = ChannelTrack(slot: "orig", name: "Оригинал", label: "Оригинал (fr)", lang: "fr")
        let subRu = ChannelTrack(slot: "ru", name: "Русские", label: "Русские", lang: "ru")
        let subEn = ChannelTrack(slot: "en", name: "English", label: "English", lang: "en")
        let none = LiveTrackChoice()
        let ruFirst = PlaybackPrefs(audioLangs: ["ru", "en"], subMode: "off")
        let enFirst = PlaybackPrefs(audioLangs: ["eng"], subMode: "foreign", subLangs: ["ru"])
        #expect(none.audio(in: [ru, ru2, en], prefs: ruFirst, device: []) == ru)
        #expect(none.audio(in: [ru, ru2, en], prefs: enFirst, device: []) == en)
        // owner 19.11: the profile's languages first (an English phone keeps a Russian profile's voice),
        // then the device's system language, then the original, else the first
        #expect(none.audio(in: [ru, ru2, en], prefs: ruFirst, device: ["en"]) == ru)
        #expect(none.audio(in: [ru, ru2, en], prefs: enFirst, device: ["ru-RU"]) == en)
        #expect(none.audio(in: [ru, ru2, en], prefs: .none, device: ["en"]) == en)
        #expect(none.audio(in: [ru, en], prefs: PlaybackPrefs(audioLangs: ["de"]), device: ["en-GB"]) == en)
        #expect(none.audio(in: [ru, orig], prefs: enFirst, device: ["de"]) == orig)
        #expect(none.audio(in: [ru, ru2], prefs: enFirst, device: ["de"]) == ru)
        #expect(none.audio(in: [orig], prefs: enFirst, device: []) == orig)
        #expect(none.audio(in: [], prefs: ruFirst) == nil)
        // off: none; foreign: only when the voice is not one of the profile's languages; always: the first wanted
        #expect(none.subtitles(in: [subRu, subEn], audio: ru, prefs: ruFirst) == nil)
        #expect(none.subtitles(in: [subRu, subEn], audio: en, prefs: enFirst) == nil)
        #expect(none.subtitles(in: [subRu, subEn], audio: ru, prefs: enFirst) == subRu)
        let always = PlaybackPrefs(audioLangs: ["ru"], subMode: "always", subLangs: ["en"])
        #expect(none.subtitles(in: [subRu, subEn], audio: ru, prefs: always) == subEn)
        #expect(none.subtitles(in: [subRu], audio: ru, prefs: always) == nil)
        // the viewer's choice (by name) wins where the programme has it,
        // else the first entry of its language, else the default
        let picked = LiveTrackChoice(audio: .init(ru2), subtitles: .some(.init(subEn)))
        #expect(picked.audio(in: [ru, ru2, en], prefs: enFirst) == ru2)
        #expect(picked.audio(in: [ru, en], prefs: enFirst) == ru)
        #expect(picked.audio(in: [orig, en], prefs: enFirst, device: []) == en)
        #expect(picked.subtitles(in: [subRu, subEn], audio: ru2, prefs: ruFirst) == subEn)
        #expect(picked.subtitles(in: [subRu], audio: ru2, prefs: ruFirst) == nil)
        let off = LiveTrackChoice(subtitles: .some(nil))
        #expect(off.subtitles(in: [subRu, subEn], audio: ru, prefs: always) == nil)
    }

    // Round 5: any number of voices with arbitrary names, no slots. The
    // default is the first entry of the profile's first language present;
    // a pick sticks by name and falls back by language.
    @Test func liveTracksOfAnyNameAndCount() throws {
        let json = Data(#"""
        {"itemId":1,"title":"Много голосов","start":"2026-11-12T10:00:00Z","end":"2026-11-12T12:00:00Z",
         "audio":[{"name":"Дубляж","label":"Русский — Дубляж","lang":"ru"},{"name":"LostFilm","label":"Русский — LostFilm","lang":"ru"},
                  {"name":"Кураж-Бамбей","label":"Русский — Кураж-Бамбей","lang":"ru"},{"name":"LostFilm (очищено)","label":"Русский — LostFilm (очищено)","lang":"ru"},
                  {"name":"Оригинал (English)","label":"Оригинал (English)","lang":"en"},{"name":"Français","label":"Français","lang":"fr"},
                  {"name":"Deutsch","label":"Deutsch","lang":"de"},{"name":"Español","label":"Español","lang":"es"}],
         "subtitles":[{"name":"Русские","lang":"ru"},{"name":"Русские 2","lang":"ru"},{"name":"English","lang":"en"},{"name":"Français","lang":"fr"},{"name":"Deutsch","lang":"de"}]}
        """#.utf8)
        let p = try APIClient.decoder.decode(ChannelProgram.self, from: json)
        let audio = try #require(p.audio), subs = try #require(p.subtitles)
        #expect(audio.count == 8 && subs.count == 5)
        #expect(Set(audio.map(\.id)).count == 8)
        #expect(audio[1].slot == "LostFilm" && subs[0].label == "Русские")
        let none = LiveTrackChoice()
        #expect(none.audio(in: audio, prefs: PlaybackPrefs(audioLangs: ["ru"]), device: [])?.name == "Дубляж")
        #expect(none.audio(in: audio, prefs: PlaybackPrefs(audioLangs: ["de", "ru"]), device: [])?.name == "Deutsch")
        // nothing of the device's or the profile's languages: the original
        #expect(none.audio(in: audio, prefs: PlaybackPrefs(audioLangs: ["ja"]), device: ["ko"])?.name == "Оригинал (English)")
        #expect(none.audio(in: audio, prefs: PlaybackPrefs(audioLangs: ["ru"]), device: ["fr"])?.name == "Дубляж")
        #expect(none.audio(in: audio, prefs: PlaybackPrefs(), device: ["fr"])?.name == "Français")
        var pick = LiveTrackChoice(audio: .init(audio[3]))
        #expect(pick.audio(in: audio, prefs: PlaybackPrefs(audioLangs: ["en"]))?.name == "LostFilm (очищено)")
        // the next programme has no such voice: the first of its language
        let other = [ChannelTrack(name: "English", label: "English", lang: "en"), ChannelTrack(name: "Многоголосый", label: "Многоголосый", lang: "ru")]
        #expect(pick.audio(in: other, prefs: PlaybackPrefs(audioLangs: ["en"]))?.name == "Многоголосый")
        pick.subtitles = .some(.init(subs[1]))
        #expect(pick.subtitles(in: subs, audio: audio[0], prefs: PlaybackPrefs())?.name == "Русские 2")
        #expect(pick.subtitles(in: [subs[0]], audio: audio[0], prefs: PlaybackPrefs())?.name == "Русские")
    }

    // An uploaded logo: `logoUrl` on the channel, absent without one; the
    // guide's rows take it from the channel list when they come without.
    @Test func channelLogos() throws {
        let json = Data(#"{"channels":[{"id":1,"number":1,"name":"A","category":"","logoUrl":"/api/channels/1/logo.png?v=2"},{"id":2,"number":2,"name":"B","category":""}]}"#.utf8)
        let list = try APIClient.decoder.decode(ChannelList.self, from: json)
        #expect(list.channels[0].logoUrl == "/api/channels/1/logo.png?v=2" && list.channels[1].logoUrl == nil)
        let w = ChannelEPGWindow(from: at(0), to: at(3600), channels: [ChannelEPG(id: 1, number: 1, name: "A"), ChannelEPG(id: 2, number: 2, name: "B")])
        let merged = w.withLogos(from: list.channels)
        #expect(merged.channels.map(\.logoUrl) == ["/api/channels/1/logo.png?v=2", nil])
        #expect(merged.channels[0].channel.logoUrl == "/api/channels/1/logo.png?v=2")
    }

    // The master's renditions, and which AVFoundation option is which.
    @Test func liveRenditionsFromTheMaster() {
        let master = """
        #EXTM3U
        #EXT-X-VERSION:6
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Дубляж",LANGUAGE="ru",DEFAULT=YES,AUTOSELECT=YES,CHANNELS="2",URI="audio-0.m3u8?mk=k"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="LostFilm, 2",LANGUAGE="ru",DEFAULT=NO,AUTOSELECT=NO,CHANNELS="2",URI="audio-1.m3u8?mk=k"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Оригинал (English)",LANGUAGE="en",DEFAULT=NO,AUTOSELECT=YES,CHANNELS="2",URI="audio-2.m3u8?mk=k"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",DEFAULT=NO,AUTOSELECT=NO,CHANNELS="2",URI="audio-3.m3u8?mk=k"
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="sub",NAME="Русские",LANGUAGE="ru",DEFAULT=NO,AUTOSELECT=YES,FORCED=NO,URI="subs-0.m3u8?mk=k"
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="sub",NAME="English",LANGUAGE="en",DEFAULT=NO,AUTOSELECT=YES,FORCED=NO,URI="subs-1.m3u8?mk=k"
        #EXT-X-STREAM-INF:BANDWIDTH=6000000,AUDIO="aud",SUBTITLES="sub"
        video.m3u8?mk=k
        """
        let r = LiveRenditions(master: master)
        #expect(r.audio.map(\.name) == ["Дубляж", "LostFilm, 2", "Оригинал (English)", "English"])
        #expect(r.audio[1].uri == "audio-1.m3u8?mk=k" && r.audio[0].isDefault && !r.audio[1].isDefault)
        #expect(r.subtitles.map(\.language) == ["ru", "en"])
        // the asset kept the NAMEs: by name, whatever the order
        let named: [(name: String, lang: String)] = [("English", "en"), ("Дубляж", "ru"), ("LostFilm, 2", "ru"), ("Оригинал (English)", "en")]
        #expect(LiveRenditions.option(named: "Оригинал (English)", lang: "en", options: named, renditions: r.audio) == 3)
        // renamed by language (Английский, Русский…), same count, languages line up: the master's order
        let renamed: [(name: String, lang: String)] = [("Русский", "ru"), ("Русский", "ru"), ("Английский", "en"), ("Английский", "en")]
        #expect(LiveRenditions.option(named: "LostFilm, 2", lang: "ru", options: renamed, renditions: r.audio) == 1)
        #expect(LiveRenditions.option(named: "English", lang: "en", options: renamed, renditions: r.audio) == 3)
        #expect(LiveRenditions.name(ofOption: 2, options: renamed, renditions: r.audio) == "Оригинал (English)")
        // a group that is not the master's order (languages disagree): within each language, in order
        let shuffled: [(name: String, lang: String)] = [("Английский", "en"), ("Русский", "ru"), ("Английский", "en"), ("Русский", "ru")]
        #expect(LiveRenditions.option(named: "English", lang: "en", options: shuffled, renditions: r.audio) == 2)
        #expect(LiveRenditions.option(named: "Дубляж", lang: "ru", options: shuffled, renditions: r.audio) == 1)
        #expect(LiveRenditions.option(named: "LostFilm, 2", lang: "ru", options: shuffled, renditions: r.audio) == 3)
        // a name the run does not carry: the first option of its language
        #expect(LiveRenditions.option(named: "Кураж-Бамбей", lang: "ru", options: renamed, renditions: r.audio) == 0)
        // no master (an older server): a titled option, else the language
        #expect(LiveRenditions.option(named: "English", lang: "en", options: named, renditions: []) == 0)
        #expect(LiveRenditions.option(named: "English", lang: "en-US", options: renamed, renditions: []) == 2)
        #expect(LiveRenditions.option(named: "English", lang: "en", options: [], renditions: r.audio) == nil)
        #expect(LiveRenditions(master: "not a playlist").isEmpty)
    }

    // A list read a while ago: `next` moves up once `now` is over, then nothing.
    @Test func channelOnAirFromTheList() {
        let a = ChannelProgram(itemId: 1, title: "A", start: at(0), end: at(100))
        let b = ChannelProgram(itemId: 2, title: "B", start: at(100), end: at(200))
        let c = Channel(id: 1, number: 1, name: "C", category: "", now: a, next: b)
        #expect(c.onAir(at: at(50)) == (a, b))
        #expect(c.onAir(at: at(150)) == (b, nil))
        #expect(c.onAir(at: at(250)) == (nil, nil))
    }
}

@Suite struct ChannelEndpointTests {
    private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub) {
        let host = Stub.host()
        let stub = Stub(handler)
        Stub.register(stub, host: host)
        let resolver = AddressResolver(addresses: [URL(string: "http://\(host):8420")!], probe: { _ in nil })
        return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub)
    }

    @Test func channelsAndGuideAreSigned() async throws {
        let channels = try fixtureText("channels"), guide = try fixtureText("channels-6-guide")
        let (api, stub) = client { seen in
            .respond(.json(seen.url.path == "/api/channels" ? channels : guide))
        }
        #expect(try await api.channels().channels.count == 6)
        #expect(try await api.channelGuide(id: 6, hours: 2).channel.id == 6)
        #expect(stub.requests.map(\.url.path) == ["/api/channels", "/api/channels/6/guide"])
        #expect(stub.requests[1].url.query() == "hours=2")
        #expect(stub.requests.allSatisfy { $0.header("Authorization") == "Bearer tok" })
    }

    // Favourites and the last channel: the only writes of «ТВ».
    @Test func favoriteLastAndEPG() async throws {
        let epg = try fixtureText("channels-epg")
        let (api, stub) = client { seen in
            seen.url.path == "/api/channels/epg" ? .respond(.json(epg)) : .respond(.data(Data(), status: 204))
        }
        try await api.setChannelFavorite(id: 4, true)
        try await api.setChannelFavorite(id: 4, false)
        try await api.setLastChannel(id: 9)
        let w = try await api.channelEPG(from: Date(timeIntervalSince1970: 1_794_441_600), hours: 30)
        #expect(w.channels.count == 6)
        #expect(stub.requests.map { "\($0.method) \($0.url.path)" } == [
            "PUT /api/channels/4/favorite", "DELETE /api/channels/4/favorite", "PUT /api/channels/last", "GET /api/channels/epg"])
        #expect(String(data: stub.requests[2].body ?? Data(), encoding: .utf8) == #"{"channelId":9}"#)
        #expect(stub.requests[3].url.query()?.contains("hours=24") == true)
        #expect(stub.requests[3].url.query()?.contains("from=2026-11-12T") == true)
    }

    // The profile's interface language: read, and pinned with PUT.
    @Test func uiLanguageRoute() async throws {
        let (api, stub) = client { seen in
            seen.method == "PUT" ? .respond(.json(#"{"language":"en","effective":"en"}"#))
                                 : .respond(.json(#"{"language":"","effective":"ru"}"#))
        }
        let got = try await api.uiLanguage()
        #expect(got == UILanguage(language: "", effective: "ru"))
        let set = try await api.setUILanguage("en")
        #expect(set.effective == "en")
        #expect(stub.requests.map { "\($0.method) \($0.url.path)" } == ["GET /api/me/ui-language", "PUT /api/me/ui-language"])
        #expect(String(data: stub.requests[1].body ?? Data(), encoding: .utf8) == #"{"language":"en"}"#)
        // an older server's answer without the fields: nothing known
        #expect(try APIClient.decoder.decode(UILanguage.self, from: Data("{}".utf8)) == UILanguage())
    }

    private func live(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (URL, Stub) {
        let host = Stub.host()
        let stub = Stub(handler)
        Stub.register(stub, host: host)
        return (URL(string: "http://\(host):8420/api/channels/live/4/index.m3u8?mk=v1.key")!, stub)
    }

    @Test func liveWaiterWaitsForTheStart() async throws {
        let n = Counter(), starts = Counter()
        let (url, stub) = live { _ in
            n.next() <= 2
                ? .respond(.json(#"{"error":"Канал запускается — повторите через пару секунд"}"#, status: 503, headers: ["Retry-After": "0"]))
                : .respond(.data(Data("#EXTM3U\n".utf8)))
        }
        try await LiveWaiter.wait(url: url, using: Stub.session(), timeout: 10) { _ = starts.next() }
        #expect(stub.requests.count == 3)
        #expect(starts.count == 2)
        #expect(stub.requests.allSatisfy { $0.url.query()?.contains("mk=v1.key") == true })
    }

    @Test func liveWaiterShowsTheServersWords() async throws {
        // the limit of channels at once: a long Retry-After is not a start
        let (busy, stub) = live { _ in
            .respond(.json(#"{"error":"Сейчас идёт слишком много каналов — попробуйте позже"}"#, status: 503, headers: ["Retry-After": "30"]))
        }
        await #expect(throws: APIError.server(status: 503, message: "Сейчас идёт слишком много каналов — попробуйте позже")) {
            try await LiveWaiter.wait(url: busy, using: Stub.session(), timeout: 10)
        }
        #expect(stub.requests.count == 1)
        let (empty, _) = live { _ in .respond(.json(#"{"error":"На канале сейчас нечего показывать"}"#, status: 503)) }
        await #expect(throws: APIError.server(status: 503, message: "На канале сейчас нечего показывать")) {
            try await LiveWaiter.wait(url: empty, using: Stub.session(), timeout: 10)
        }
        let (over, _) = live { _ in .respond(.json(#"{"error":"Время на сегодня закончилось"}"#, status: 403)) }
        await #expect(throws: APIError.forbidden("Время на сегодня закончилось", remotePasswordless: false)) {
            try await LiveWaiter.wait(url: over, using: Stub.session(), timeout: 10)
        }
        let (gone, _) = live { _ in .respond(.json(#"{"error":"Канал не найден"}"#, status: 404)) }
        await #expect(throws: APIError.notFound("Канал не найден")) {
            try await LiveWaiter.wait(url: gone, using: Stub.session(), timeout: 10)
        }
    }

    @Test func liveWaiterGivesUpWithTheLastAnswer() async throws {
        let (url, stub) = live { _ in
            .respond(.json(#"{"error":"Канал запускается — повторите через пару секунд"}"#, status: 503, headers: ["Retry-After": "0"]))
        }
        // the waiter's own clock: each pause moves it, no real second is waited
        let clock = Mutex(Date(timeIntervalSince1970: 0))
        let started = Date()
        await #expect(throws: APIError.server(status: 503, message: "Канал запускается — повторите через пару секунд")) {
            try await LiveWaiter.wait(url: url, using: Stub.session(), timeout: 1,
                                      now: { clock.withLock { $0 } },
                                      sleep: { pause in clock.withLock { $0 += pause } })
        }
        #expect(Date().timeIntervalSince(started) < 5)
        // 0.05 s pauses fill the one-second budget; the last answer is thrown, not a timeout of its own
        #expect((21...22).contains(stub.requests.count))
    }

}
