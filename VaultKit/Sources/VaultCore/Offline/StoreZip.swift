import Foundation

/// Expands the server's comic page zips (`/api/comics/{fileId}/pages.zip`):
/// store-only entries written by Go's `archive/zip`. Go's writer sets flag
/// 0x8 and writes the CRC and sizes as 0 in the local headers (the real
/// values follow the data), so the sizes come from the central directory
/// and a local header is only skipped over.
public enum StoreZip {
    public enum Failure: Error, Equatable {
        case notAZip
        case zip64
        case unsupportedMethod(UInt16)
        case badName(String)
        case truncated
    }

    /// Writes every entry into `dir` (created) and returns the files in
    /// central-directory order.
    @discardableResult
    public static func extract(_ zip: URL, to dir: URL) throws -> [URL] {
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        let entries = try centralDirectory(data)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [URL] = []
        for e in entries {
            // local header: 30 bytes, then the name and the extra field
            guard e.offset + 30 <= data.count, data.u32(e.offset) == 0x0403_4b50 else { throw Failure.truncated }
            let start = e.offset + 30 + Int(data.u16(e.offset + 26)) + Int(data.u16(e.offset + 28))
            guard start + e.size <= data.count else { throw Failure.truncated }
            let url = dir.appending(path: e.name)
            if e.name.hasSuffix("/") {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.subdata(in: data.startIndex + start..<data.startIndex + start + e.size).write(to: url, options: .atomic)
            out.append(url)
        }
        return out
    }

    private struct Entry {
        var name: String
        var size: Int
        var offset: Int
    }

    private static func centralDirectory(_ data: Data) throws -> [Entry] {
        // the end-of-central-directory record: 22 bytes plus a comment of up to 64 KB
        guard data.count >= 22 else { throw Failure.notAZip }
        var eocd = -1
        var i = data.count - 22
        while i >= max(0, data.count - 22 - 0xFFFF) {
            if data.u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notAZip }
        let count = Int(data.u16(eocd + 10))
        let cdSize = data.u32(eocd + 12)
        let cdOffset = data.u32(eocd + 16)
        if count == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF { throw Failure.zip64 }
        var p = Int(cdOffset)
        var entries: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= data.count, data.u32(p) == 0x0201_4b50 else { throw Failure.truncated }
            let method = data.u16(p + 10)
            let compressed = data.u32(p + 20)
            let uncompressed = data.u32(p + 24)
            let nameLength = Int(data.u16(p + 28))
            let extraLength = Int(data.u16(p + 30))
            let commentLength = Int(data.u16(p + 32))
            let offset = data.u32(p + 42)
            guard p + 46 + nameLength <= data.count else { throw Failure.truncated }
            let nameBytes = data.subdata(in: data.startIndex + p + 46..<data.startIndex + p + 46 + nameLength)
            let name = String(decoding: nameBytes, as: UTF8.self)
            if compressed == 0xFFFF_FFFF || uncompressed == 0xFFFF_FFFF || offset == 0xFFFF_FFFF { throw Failure.zip64 }
            guard method == 0 else { throw Failure.unsupportedMethod(method) }
            guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"),
                  !name.split(separator: "/").contains("..") else { throw Failure.badName(name) }
            entries.append(Entry(name: name, size: Int(compressed), offset: Int(offset)))
            p += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }
}

private extension Data {
    func u16(_ at: Int) -> UInt16 {
        UInt16(self[startIndex + at]) | UInt16(self[startIndex + at + 1]) << 8
    }

    func u32(_ at: Int) -> UInt32 {
        UInt32(u16(at)) | UInt32(u16(at + 2)) << 16
    }
}
