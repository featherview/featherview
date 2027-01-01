// Writes the disk image background. Used by scripts/dmg.sh.
import FeatherviewCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else { fail("Usage: featherview-dmg <output folder>") }
let out = CommandLine.arguments[1]

let outDir = URL(fileURLWithPath: out)
do { try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true) } catch {
    fail("Can't create \(out)")
}
for (name, scale) in [("background.png", 1), ("background@2x.png", 2)] {
    let url = outDir.appending(path: name)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fail("Can't write \(url.path)")
    }
    // 72 dpi per point, so tiffutil pairs the two as 1x and 2x.
    let dpi = 72 * scale
    CGImageDestinationAddImage(dest, DiskImageArt.render(scale: scale),
                               [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fail("Can't write \(url.path)") }
}
