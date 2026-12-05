import Foundation

/// TIFF with old-style JPEG (compression 6, TIFF 6.0's first JPEG scheme), as old scanners and Microsoft Office
/// Document Scanning wrote it. ImageIO can't read it, but such files carry a whole JPEG stream, which it can.
enum OldJPEGTIFF {
    /// The JPEG stream the first IFD's JPEGInterchangeFormat (513) and its length (514) point at; nil for any
    /// other TIFF. shortcut: files with only per-strip data and tables in tags (no 513) can't be opened; read
    /// those if users send one.
    static func jpeg(_ data: Data) -> Data? {
        let bytes = [UInt8](data.prefix(8))
        guard bytes.count == 8, bytes[0] == bytes[1], bytes[0] == UInt8(ascii: "I") || bytes[0] == UInt8(ascii: "M")
        else { return nil }
        let little = bytes[0] == UInt8(ascii: "I"), base = data.startIndex
        func int(_ offset: Int, _ count: Int) -> Int? {
            guard offset >= 0, offset <= data.count - count else { return nil }
            let b = data[base + offset ..< base + offset + count]
            return (little ? b.reversed() : Array(b)).reduce(0) { $0 << 8 | Int($1) }
        }
        guard int(2, 2) == 42, let ifd = int(4, 4), let n = int(ifd, 2), n > 0 else { return nil }
        var tags: [Int: Int] = [:]
        for e in 0..<n {
            let at = ifd + 2 + e * 12
            guard let tag = int(at, 2), let type = int(at + 2, 2), let count = int(at + 4, 4) else { return nil }
            guard [259, 513, 514].contains(tag), count == 1, type == 3 || type == 4 else { continue }
            tags[tag] = int(at + 8, type == 3 ? 2 : 4)
        }
        guard tags[259] == 6, let start = tags[513], let length = tags[514], length > 2,
              start >= 0, start <= data.count - length else { return nil }
        let stream = Data(data[base + start ..< base + start + length])
        return stream.starts(with: [0xFF, 0xD8]) ? stream : nil
    }
}
