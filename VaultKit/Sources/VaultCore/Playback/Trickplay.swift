import Foundation

/// `GET /api/files/{id}/trickplay`: the scrub previews of a library file
/// (web api/types.ts TrickplayIndex). Frame i shows [i·interval,
/// (i+1)·interval) s and sits in sheet ⌊i / (columns·rows)⌋ at column
/// i % columns, row ⌊i / columns⌋ % rows; every sheet is columns·width ×
/// rows·height px.
public struct TrickplayIndex: Codable, Equatable, Sendable {
    public var version: Int
    /// Changes when the previews are made again; sheet URLs carry it.
    public var key: String
    public var interval: Double
    public var width: Double
    public var height: Double
    public var columns: Int
    public var rows: Int
    public var count: Int
    public var sheets: Int

    public init(version: Int = 1, key: String, interval: Double, width: Double, height: Double,
                columns: Int, rows: Int, count: Int, sheets: Int) {
        self.version = version
        self.key = key
        self.interval = interval
        self.width = width
        self.height = height
        self.columns = columns
        self.rows = rows
        self.count = count
        self.sheets = sheets
    }

    /// One frame's place: the sheet, its column and row (web trickplay.ts tileAt).
    public struct Tile: Equatable, Sendable {
        public var sheet: Int
        public var column: Int
        public var row: Int
        public init(sheet: Int, column: Int, row: Int) {
            self.sheet = sheet
            self.column = column
            self.row = row
        }
    }

    /// The tile showing `seconds` of the file (the last one past the end); nil without frames.
    public func tile(at seconds: Double) -> Tile? {
        guard count > 0, interval > 0, columns > 0, rows > 0, seconds.isFinite else { return nil }
        let i = min(max(Int((seconds / interval).rounded(.down)), 0), count - 1)
        let per = columns * rows
        let j = i % per
        return Tile(sheet: i / per, column: j % columns, row: j / columns)
    }

    /// The server path of sheet `n` (`?v=` the key: a cached sheet stays current).
    public func sheetPath(fileId: Int64, _ n: Int) -> String {
        let v = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
        return "/api/files/\(fileId)/trickplay/\(n).jpg?v=\(v)"
    }
}

extension APIClient {
    /// `GET /api/files/{id}/trickplay`: the file's scrub previews; nil until
    /// the server has made them (404).
    public func trickplay(fileId: Int64) async throws -> TrickplayIndex? {
        do {
            let ix: TrickplayIndex = try await get("/api/files/\(fileId)/trickplay")
            return ix.sheets > 0 ? ix : nil
        } catch APIError.notFound {
            return nil
        }
    }
}
