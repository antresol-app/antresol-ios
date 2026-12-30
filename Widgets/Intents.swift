import AppIntents
import VaultCore
import WidgetKit

enum ContinueChoice: String, AppEnum {
    case everything, video, books, music
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
    static let caseDisplayRepresentations: [ContinueChoice: DisplayRepresentation] = [
        .everything: "Everything", .video: "Movies and shows", .books: "Books", .music: "Music"]
    var core: WidgetContinue { WidgetContinue(rawValue: rawValue)! }
}

enum VideoChoice: String, AppEnum {
    case everything, movies, series
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
    static let caseDisplayRepresentations: [VideoChoice: DisplayRepresentation] = [
        .everything: "Everything", .movies: "Movies", .series: "Shows"]
    var core: WidgetVideoKind { WidgetVideoKind(rawValue: rawValue)! }
}

enum SpanChoice: String, AppEnum {
    case week, twoWeeks, month
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Days ahead"
    static let caseDisplayRepresentations: [SpanChoice: DisplayRepresentation] = [.week: "A week", .twoWeeks: "Two weeks", .month: "A month"]
    var days: Int { switch self { case .week: 7; case .twoWeeks: 14; case .month: 30 } }
}

struct ContinueIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Continue"
    @Parameter(title: "Show", default: .everything) var show: ContinueChoice
}

struct UpcomingIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Coming Soon"
    @Parameter(title: "Show", default: .everything) var show: VideoChoice
    @Parameter(title: "Days ahead", default: .twoWeeks) var span: SpanChoice
}

struct RecentIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "New"
    @Parameter(title: "Show", default: .everything) var show: VideoChoice
}

struct TVIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "On TV Now"
    @Parameter(title: "Channels", description: "Favorites when none are picked") var channels: [ChannelEntity]?
}

struct ChannelEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Channel"
    static let defaultQuery = ChannelQuery()
    var id: Int
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ChannelQuery: EntityStringQuery {
    private func all() async throws -> [ChannelEntity] {
        guard let source = try WidgetSource.current() else { return [] }
        return try await source.channels().channels.map { ChannelEntity(id: Int($0.id), name: $0.name) }
    }
    /// The picked ones stay picked while the server is out of reach.
    func entities(for ids: [Int]) async throws -> [ChannelEntity] {
        guard let list = try? await all() else { return ids.map { ChannelEntity(id: $0, name: "\($0)") } }
        return ids.compactMap { id in list.first { $0.id == id } }
    }
    func suggestedEntities() async throws -> [ChannelEntity] { try await all() }
    func entities(matching string: String) async throws -> [ChannelEntity] { try await all().filter { $0.name.localizedCaseInsensitiveContains(string) } }
}
