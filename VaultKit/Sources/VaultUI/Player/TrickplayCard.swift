import ImageIO
import SwiftUI
import VaultCore

/// The scrub previews of the file playing (VideoPlayerController.trickplay).
struct TrickplayPreview: Equatable {
    var fileId: Int64
    var index: TrickplayIndex

    func sheetPath(_ n: Int) -> String { index.sheetPath(fileId: fileId, n) }
}

/// Decoded preview sheets, by client and path: their own cache with a cost
/// limit (a decoded sheet is a few MB; RemoteImage's 300 posters must not
/// fill with them). The bytes come through `APIClient.data(from:)`
/// (Bearer, the server session's URLCache).
enum TrickplaySheets {
    private final class Box {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    /// ~48 MB of decoded sheets (a 240×136 sheet is 13 MB: three or four).
    nonisolated static let costLimit = 48 << 20

    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.totalCostLimit = costLimit
        return c
    }()

    private static func key(_ api: APIClient, _ path: String) -> NSString {
        "\(api.cacheID)|\(path)" as NSString
    }

    static func cached(_ api: APIClient?, _ path: String) -> CGImage? {
        guard let api else { return nil }
        return cache.object(forKey: key(api, path))?.image
    }

    /// The decoded cost of an image (what the cache counts).
    static func cost(_ image: CGImage) -> Int { image.bytesPerRow * image.height }

    static func store(_ image: CGImage, _ api: APIClient, _ path: String) {
        cache.setObject(Box(image), forKey: key(api, path), cost: cost(image))
    }

    /// Decodes JPEG bytes now (not at first draw), so the cost is real.
    nonisolated static func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    static func load(_ api: APIClient, _ path: String) async -> CGImage? {
        if let hit = cached(api, path) { return hit }
        guard let url = imageURL(server: await api.resolver.ready(), ref: path),
              let (data, _) = try? await api.data(from: url),
              let image = await Task.detached(priority: .userInitiated, operation: { decode(data) }).value else { return nil }
        store(image, api, path)
        return image
    }
}

/// One frame of the scrub previews with its time, over the dragged point
/// of the timeline (web Scrubber.tsx).
struct TrickplayCard: View {
    var preview: TrickplayPreview
    var tile: TrickplayIndex.Tile
    var time: Double
    @Environment(\.apiClient) private var api
    /// The sheet loaded, with its path (a new sheet never shows the old one's frame).
    @State private var sheet: (path: String, image: CGImage)?

    var body: some View {
        let ix = preview.index
        let w = Tokens.Control.trickplayWidth
        let h = ix.width > 0 ? (w * ix.height / ix.width).rounded() : w * 9 / 16
        let path = preview.sheetPath(tile.sheet)
        VStack(spacing: Tokens.Spacing.s1) {
            ZStack(alignment: .topLeading) {
                Tokens.Colors.stage
                if let image = sheet?.path == path ? sheet?.image : TrickplaySheets.cached(api, path) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: w * CGFloat(ix.columns), height: h * CGFloat(ix.rows))
                        .offset(x: -w * CGFloat(tile.column), y: -h * CGFloat(tile.row))
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.thumb, style: .continuous))
            Text(L10n.clock(time))
                .font(Tokens.Typography.rowDetail)
                .foregroundStyle(Tokens.Colors.onMedia)
        }
        .padding(Tokens.Spacing.s1)
        .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        .task(id: path) {
            guard let api else { return }
            if let image = await TrickplaySheets.load(api, path) { sheet = (path, image) }
        }
    }
}
