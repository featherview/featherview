import Foundation
import Testing
@testable import FeatherviewCore

@Suite struct OldJPEGTIFFTests {
    /// A TIFF as old scanners wrote it: compression 6, the whole JPEG stream right after the header, and
    /// JPEGInterchangeFormat (513) and its length (514) pointing at it.
    static func oldJPEGTIFF(bigEndian: Bool = false, width: Int = 40, height: Int = 24) throws -> (tiff: Data, jpeg: Data) {
        let dir = try Fixtures.makeTempDir()
        let jpeg = try Data(contentsOf: try Fixtures.writeImage(to: dir.appendingPathComponent("j.jpg"), width: width, height: height))
        func u16(_ v: Int) -> [UInt8] { let b = [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]; return bigEndian ? b.reversed() : b }
        func u32(_ v: Int) -> [UInt8] { let b = (0..<4).map { UInt8(v >> ($0 * 8) & 0xFF) }; return bigEndian ? b.reversed() : b }
        let ifd = 8 + jpeg.count
        // SHORT values sit at the start of the 4-byte field.
        func entry(_ tag: Int, _ type: Int, _ value: Int) -> [UInt8] {
            u16(tag) + u16(type) + u32(1) + (type == 3 ? u16(value) + [0, 0] : u32(value))
        }
        var bytes: [UInt8] = bigEndian ? Array("MM".utf8) : Array("II".utf8)
        bytes += u16(42) + u32(ifd) + Array(jpeg)
        let entries = [entry(256, 3, width), entry(257, 3, height), entry(259, 3, 6), entry(262, 3, 6),
                       entry(277, 3, 3), entry(513, 4, 8), entry(514, 4, jpeg.count)]
        bytes += u16(entries.count) + entries.flatMap { $0 } + u32(0)
        return (Data(bytes), jpeg)
    }

    @Test(arguments: [false, true]) func findsTheJPEGStream(bigEndian: Bool) throws {
        let (tiff, jpeg) = try Self.oldJPEGTIFF(bigEndian: bigEndian)
        #expect(OldJPEGTIFF.jpeg(tiff) == jpeg)
    }

    @Test func otherTIFFsAndDamagedOnesGiveNothing() throws {
        let plain = TIFFFixture.make(width: 4, height: 2, pixels: Array(repeating: (1, 2, 3), count: 8))
        #expect(OldJPEGTIFF.jpeg(plain) == nil)
        let (tiff, _) = try Self.oldJPEGTIFF()
        #expect(OldJPEGTIFF.jpeg(tiff.prefix(tiff.count - 30)) == nil)  // IFD cut off
        var outside = tiff
        outside[9] = 0xFF  // the stream no longer starts with a JPEG marker
        #expect(OldJPEGTIFF.jpeg(outside) == nil)
        #expect(OldJPEGTIFF.jpeg(Data()) == nil)
    }

    @Test func viewerAndInfoOpenIt() throws {
        let url = try Fixtures.makeTempDir().appendingPathComponent("scan.tif")
        try Self.oldJPEGTIFF(width: 40, height: 24).tiff.write(to: url)
        let image = try ImageDecoder.decode(url)
        #expect((image.width, image.height) == (40, 24))
        #expect(ImageDecoder.displaySize(of: url) == CGSize(width: 40, height: 24))
    }
}
