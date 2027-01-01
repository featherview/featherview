import CoreGraphics
import Testing
@testable import FeatherviewCore

@Suite struct DiskImageArtTests {
    func pixels(_ image: CGImage) throws -> RGBAImage { try #require(RGBAImage(image)) }

    @Test func renderHasTheSize() {
        let image = DiskImageArt.render(scale: 2)
        #expect(image.width == 1840)
        #expect(image.height == 560)
    }

    @Test func renderIsDark() throws {
        let image = try pixels(DiskImageArt.render(scale: 1))
        var sum = 0.0
        for y in 0..<image.height / 2 {
            for x in 0..<image.width {
                let p = image[x, y]
                sum += (0.2126 * Double(p.r) + 0.7152 * Double(p.g) + 0.0722 * Double(p.b)) / 255
            }
        }
        #expect(sum / Double(image.width * image.height / 2) < 0.2)
    }

    /// Finder writes the icon names in dark grey over a background picture, in light and dark mode alike,
    /// so each name sits on a light plate.
    @Test func iconNamesSitOnLightPlates() throws {
        let image = try pixels(DiskImageArt.render(scale: 1))
        for slot in DiskImageArt.slots {
            let p = image[Int(slot.x), Int(slot.y) + DiskImageArt.labelBelowIcon]
            let luminance: Double = 0.2126 * Double(p.r) + 0.7152 * Double(p.g) + 0.0722 * Double(p.b)
            #expect(luminance / 255 > 0.8)
        }
    }
}
