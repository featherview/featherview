import CoreGraphics
import Foundation

/// The disk image window's background: dark, a faint feather, an arrow from the app to Applications.
/// Drawn in points from the bottom-leading corner (Core Graphics).
public enum DiskImageArt {
    public static let size = CGSize(width: 920, height: 280)
    /// Icon centres in Finder's coordinates (points from the top-leading corner); `scripts/dmg.sh` uses the same.
    static let appSlot = CGPoint(x: 300, y: 130), applicationsSlot = CGPoint(x: 620, y: 130)
    static let slots = [appSlot, applicationsSlot]
    /// How far below an icon's centre Finder centres its name at icon size 96 (measured).
    static let labelBelowIcon = 64

    public static func render(scale: Int) -> CGImage {
        let scale = max(1, scale)
        let ctx = CGContext(data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale,
                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        background(ctx)
        feather(ctx)
        arrow(ctx)
        labelPlates(ctx)
        return ctx.makeImage()!
    }

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    private static func background(_ ctx: CGContext) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [rgb(0x2b2b36), rgb(0x0f0f13)] as CFArray, locations: [0, 1])!
        let centre = CGPoint(x: size.width / 2, y: size.height - 150)
        ctx.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 620,
                               options: [.drawsAfterEndLocation])
    }

    /// A quill of thin lines in the trailing corner.
    private static func feather(_ ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(rgb(0xffc766, 0.14))
        ctx.setLineWidth(1.25)
        ctx.setLineCap(.round)
        let start = CGPoint(x: 892, y: 82), control = CGPoint(x: 870, y: 172), end = CGPoint(x: 800, y: 244)
        ctx.move(to: start)
        ctx.addQuadCurve(to: end, control: control)
        // Barbs: from points along the shaft, swept back towards the quill's base, longest in the middle.
        for i in 3...18 {
            let t = CGFloat(i) / 20, u = 1 - t
            let p = CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                            y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
            let length = 34 * sin(t * .pi)
            ctx.move(to: p)
            ctx.addLine(to: CGPoint(x: p.x - length * 0.9, y: p.y - length * 0.55))
            ctx.move(to: p)
            ctx.addLine(to: CGPoint(x: p.x + length * 0.55, y: p.y - length * 0.75))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Finder writes icon names in dark grey over a background picture, in light and dark mode alike, so
    /// each name sits on a light plate.
    private static func labelPlates(_ ctx: CGContext) {
        ctx.setFillColor(rgb(0xe7e7ec, 0.92))
        for slot in slots {
            let y = size.height - slot.y - CGFloat(labelBelowIcon)
            let plate = CGRect(x: slot.x - 56, y: y - 10, width: 112, height: 20)
            ctx.addPath(CGPath(roundedRect: plate, cornerWidth: 10, cornerHeight: 10, transform: nil))
            ctx.fillPath()
        }
    }

    private static func arrow(_ ctx: CGContext) {
        let y = size.height - appSlot.y, from = appSlot.x + 72, to = applicationsSlot.x - 72
        ctx.saveGState()
        ctx.setStrokeColor(rgb(0xffffff, 0.35))
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: from, y: y))
        ctx.addLine(to: CGPoint(x: to, y: y))
        ctx.move(to: CGPoint(x: to - 12, y: y + 12))
        ctx.addLine(to: CGPoint(x: to, y: y))
        ctx.addLine(to: CGPoint(x: to - 12, y: y - 12))
        ctx.strokePath()
        ctx.restoreGState()
    }
}
