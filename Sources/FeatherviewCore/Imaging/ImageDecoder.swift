import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

public enum DecodeError: Error, Equatable {
    case unreadable(URL)
}

/// A screen's size in pixels (points × backing scale).
public struct PixelSize: Hashable, Sendable {
    public let width: Int
    public let height: Int
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// A screen's `points` at its backing `scale`, rounded: a scaled display's fractional points land between pixels.
    public init(points: CGSize, scale: CGFloat) {
        self.init(width: Int((points.width * scale).rounded()), height: Int((points.height * scale).rounded()))
    }

    /// The screen a decode fits when none is seen (no display, an extension): a common Retina size, so a huge
    /// image never decodes at full size.
    public static let fallbackScreen = PixelSize(width: 3024, height: 1964)

    /// The screens' pixel sizes from their points and backing scales, `fallbackScreen` when there are none.
    public static func screens(_ screens: [(points: CGSize, scale: CGFloat)]) -> [PixelSize] {
        screens.isEmpty ? [fallbackScreen] : screens.map { PixelSize(points: $0.points, scale: $0.scale) }
    }
}

/// Pictures of the Photos library (`featherview-photos:` URLs), from PhotoKit in the app. Calls block and run on
/// `DecodeQueue` threads like ImageIO.
public protocol LibraryImages: Sendable {
    /// The picture for a `.fit` or `.thumbnail` target, drawn into `colorSpace`.
    func image(_ url: URL, target: DecodeTarget, colorSpace: CGColorSpace?) throws -> CGImage
    /// Pixel size and creation date (`modified`); `bytes` nil, `values` empty.
    func info(_ url: URL) -> FileInfo
    /// The current version fetched into the cache folder, for everything that needs a real file.
    func file(_ url: URL) throws -> URL
}

public enum ImageDecoder {
    /// Set once by the app at launch, like `ImageEncoder.jxlEncoder`; nil: every library picture is unreadable.
    nonisolated(unsafe) public static var library: (any LibraryImages)?

    /// A display decode of a library picture: `.fit` and `.thumbnail` from the library, `.full` and `.step` from
    /// its fetched file.
    static func libraryImage(_ url: URL, target: DecodeTarget, hdr: Bool, colorSpace: CGColorSpace?) throws -> CGImage {
        guard let library else { throw DecodeError.unreadable(url) }
        switch target {
        case .fit, .thumbnail: return try library.image(url, target: target, colorSpace: colorSpace)
        case .full: return try decode(library.file(url), halvingSteps: true, hdr: hdr, colorSpace: colorSpace)
        case .step(let step):
            return try decode(library.file(url), halvingSteps: true, step: step, hdr: hdr, colorSpace: colorSpace)
        }
    }

    /// HDR display needs macOS 15 (spec "Formats").
    public static var supportsHDR: Bool { if #available(macOS 15, *) { true } else { false } }

    /// Pages of a multi-page TIFF; 1 for every other file, so GIF frames and HEIC image sequences
    /// are not browsed as pages (spec: GIF shows its first frame). `source`: the file's, when already open.
    public static func pageCount(of url: URL, source: CGImageSource? = nil) -> Int {
        if PhotosLocation.isLibrary(url) { return 1 }
        if let own = OwnDecoders.format(for: url) {
            return (try? Data(contentsOf: url, options: .mappedIfSafe)).map { max(own.pageCount($0), 1) } ?? 1
        }
        guard let source = source ?? CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source),
              UTType(type as String)?.conforms(to: .tiff) == true else { return 1 }
        return max(CGImageSourceGetCount(source), 1)
    }

    /// Pixel size as displayed, with EXIF orientation applied. nil if the file isn't a readable image.
    /// `source`: the file's, when already open.
    public static func displaySize(of url: URL, page: Int = 0, source: CGImageSource? = nil) -> CGSize? {
        if PhotosLocation.isLibrary(url) { return library?.info(url).pixelSize }
        if let own = OwnDecoders.format(for: url) {
            // Mapped, so only the header's pages are read from disk.
            return (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { own.size($0, page) }
        }
        return (source ?? imageSource(url)).flatMap { displaySize(of: $0, page: page) }
    }

    /// ImageIO's source for `url`; for an old-style JPEG TIFF, which ImageIO reads as empty, one for its JPEG stream.
    static func imageSource(_ url: URL, _ options: [CFString: Any]? = nil) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary?) else { return nil }
        guard ["tif", "tiff"].contains(url.pathExtension.lowercased()), CGImageSourceGetCount(source) == 0,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), let jpeg = OldJPEGTIFF.jpeg(data)
        else { return source }
        return CGImageSourceCreateWithData(jpeg as CFData, options as CFDictionary?) ?? source
    }

    /// `displaySize` from an ImageIO source already open.
    static func displaySize(of source: CGImageSource, page: Int) -> CGSize? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, page, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// The longest side to decode at: the smallest of full, ½, ¼, ⅛ that is still at least `target`.
    /// JPEG decodes those steps directly; any size in between costs a full decode plus a resample
    /// (12 MP to 3456 px: 100 ms instead of 40 ms). Images stay at most 2× the target per side.
    public static func decodeSize(full: Int, target: Int) -> Int {
        stepSize(full: full, step: halvingStep(full: full, target: target))
    }

    /// The longest side at halving step `step` (0 = full, 1 = ½, 2 = ¼, 3 = ⅛), rounded up as JPEG does.
    public static func stepSize(full: Int, step: Int) -> Int {
        let shift = min(max(step, 0), 3)
        return (full + (1 << shift) - 1) >> shift
    }

    /// The halving step `decodeSize` picks.
    static func halvingStep(full: Int, target: Int) -> Int {
        var step = 0
        while step < 3, stepSize(full: full, step: step + 1) >= target { step += 1 }
        return step
    }

    /// The halving step to decode at for showing an image whose longest side is `full` pixels at `factor`
    /// (1 = one image pixel per screen pixel): a factor of ½ or less needs no full decode.
    public static func zoomStep(full: Int, factor: Double) -> Int {
        halvingStep(full: full, target: Int((Double(full) * factor).rounded(.up)))
    }

    /// The halving step to decode an image of `size` (displayed) at for zoom `factor`, and whether that
    /// step is no larger than the image's own fit decode for `screens`, so it may go in the fit-sized cache.
    /// `exactFit`: the image's fit decode is `fitNeededSize`, not a halving step (`decodesAtExactFit`).
    public static func zoomDecode(size: PixelSize, factor: Double, screens: [PixelSize],
                                  exactFit: Bool = false) -> (step: Int, withinFit: Bool) {
        let full = max(size.width, size.height)
        let step = zoomStep(full: full, factor: factor)
        let fit = exactFit ? fitNeededSize(image: size, screens: screens) : fitDecodeSize(image: size, screens: screens)
        return (step, stepSize(full: full, step: step) <= fit)
    }

    /// Whether ImageIO's fit decode of `url` uses the exact needed size rather than a halving step: HEIC
    /// (and HEIF) decode no slower at it and keep fewer bytes; PNG is 10–18 % slower, JPEG decodes steps directly.
    /// PSD/PSB too: the own reader decodes them exact, and the ones it declines follow so both agree.
    public static func decodesAtExactFit(_ url: URL) -> Bool {
        ["psd", "psb"].contains(url.pathExtension.lowercased())
            || UTType(filenameExtension: url.pathExtension).map { $0.conforms(to: .heic) || $0.conforms(to: .heif) } ?? false
    }

    /// The longest side to decode an image of `image` (displayed size, orientation applied) at, so it
    /// fits any of `screens` without enlarging: the smallest halving step at or above `fitNeededSize`.
    public static func fitDecodeSize(image: PixelSize, screens: [PixelSize]) -> Int {
        decodeSize(full: max(image.width, image.height), target: fitNeededSize(image: image, screens: screens))
    }

    /// The longest side an image of `image` (displayed size) needs to fit any of `screens` without
    /// enlarging. Integer arithmetic: a 3024×4032 portrait on a 2016 px high screen needs exactly 2016,
    /// and Double can give 2016.0000001, which picks full size.
    public static func fitNeededSize(image: PixelSize, screens: [PixelSize]) -> Int {
        let longest = max(image.width, image.height)
        guard image.width > 0, image.height > 0 else { return longest }
        func ceilDiv(_ a: Int, _ b: Int) -> Int { (a + b - 1) / b }
        return min(screens.map {
            min(ceilDiv(longest * $0.width, image.width), ceilDiv(longest * $0.height, image.height))
        }.max() ?? longest, longest)
    }

    /// Decodes upright, downsampled so the longest side is at most `maxPixelSize` (nil = full size),
    /// or with `halvingSteps` to the faster step at or above it (see `decodeSize`), for display.
    /// Never upscales. Pixels are decoded here, not lazily at first draw, so callers can run this
    /// off the main thread and the UI never stalls on display.
    /// `screens`, in place of `maxPixelSize`: decode at `fitDecodeSize` for them (the viewer's fit mode), or at
    /// `fitNeededSize` for own formats and `decodesAtExactFit` types.
    /// `step`, in place of `maxPixelSize`: decode at that halving step (`zoomStep`, the viewer's zoom).
    /// `page` is a page of a multi-page TIFF (see `pageCount`).
    /// Display decodes (`halvingSteps`) come back at 8 bits, or with `hdr` an HDR image at up to 16
    /// bits with its extra range; other decodes keep the file's depth.
    /// Ignored before macOS 15 (`supportsHDR`) and for own formats.
    /// `colorSpace` (the screen's) applies to 8-bit display decodes: Core Animation would otherwise
    /// convert each image on the main thread when it's first shown (≈18 ms for 12 MP).
    public static func decode(_ url: URL, maxPixelSize: Int? = nil, halvingSteps: Bool = false,
                              fitting screens: [PixelSize]? = nil, step: Int? = nil, page: Int = 0,
                              hdr: Bool = false, colorSpace: CGColorSpace? = nil) throws -> CGImage {
        let image = try decodeFile(url, maxPixelSize: maxPixelSize, halvingSteps: halvingSteps, screens: screens,
                                   step: step, page: page, hdr: hdr)
        return halvingSteps ? inColorSpace(image, colorSpace) : image
    }

    /// A grid cell's picture: page / frame 0, upright, longest side `min(side, image's longest)`, 8 bits,
    /// drawn into `colorSpace` like display decodes. The file's embedded thumbnail when `acceptsEmbedded`,
    /// else a downsampled decode.
    public static func thumbnail(_ url: URL, side: Int, colorSpace: CGColorSpace?) throws -> CGImage {
        func display(_ image: CGImage) throws -> CGImage {
            guard let eight = eightBit(image) else { throw DecodeError.unreadable(url) }
            return inColorSpace(eight, colorSpace)
        }
        if let own = OwnDecoders.format(for: url) {
            let image: CGImage
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                image = try own.decode(data, 0, side)
            } catch {
                throw DecodeError.unreadable(url)
            }
            return try display(scaled(image, longestSide: side) ?? image)
        }
        if let image = try layerComposite(url, display: true, longest: { min(side, Int(max($0.width, $0.height))) }) {
            return try display(image)
        }
        guard let source = imageSource(url, [kCGImageSourceShouldCache: false]),
              let size = displaySize(of: source, page: 0)
        else { throw DecodeError.unreadable(url) }
        let full = PixelSize(width: Int(size.width), height: Int(size.height))
        // A reader failure falls back to ImageIO below: it costs speed, not the picture.
        if let reader = regionReader(url, source: source) {
            if let image = try? decode(reader, longest: min(side, max(full.width, full.height))) { return try display(image) }
            readerFailed(url)
        }
        // Neither FromImage* flag: ImageIO returns the embedded thumbnail if there is one, else decodes at `side`.
        var options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let first = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
           acceptsEmbedded(PixelSize(width: first.width, height: first.height), image: full, side: side) {
            return try display(first)
        }
        options[kCGImageSourceCreateThumbnailFromImageAlways] = true
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw DecodeError.unreadable(url) }
        return try display(image)
    }

    /// Whether an own reader decodes `url` (`regionReader`), so a zoom may decode only a part of it.
    public static func readsRegions(_ url: URL) -> Bool {
        regionReader(url, source: nil) != nil
    }

    /// The part `region` (full-size pixels) of a `readsRegions` file at halving step `step`, drawn into `colorSpace`.
    public static func decodeRegion(_ url: URL, region: CGRect, step: Int, colorSpace: CGColorSpace?) throws -> CGImage {
        // A block the reader can't read throws: ImageIO would decode the whole picture for each part.
        guard let reader = regionReader(url, source: nil),
              let image = try? reader.decode(region: region, size: RegionZoom.decodeSize(region: region, step: step))
        else { throw DecodeError.unreadable(url) }
        return inColorSpaceInBands(image, colorSpace)
    }

    /// Pictures at least this large (width × height) in a TIFF the own reader accepts go to `TIFFRaster`;
    /// smaller ones stay with ImageIO, which decodes them fast enough.
    static let ownTIFFPixels = 100_000_000

    /// The own reader for `url`, upright (ImageIO's orientation 1 or none): `PSDComposite` for a PSD/PSB it accepts,
    /// `TIFFRaster` for a TIFF it accepts of at least `ownTIFFPixels`. `source`: the file's, when already open.
    private static func regionReader(_ url: URL, source: CGImageSource?) -> (any RegionReader)? {
        if let failed = failedReads.withLock({ $0[url] }), failed == fileStamp(url) { return nil }
        let reader: (any RegionReader)?
        switch url.pathExtension.lowercased() {
        case "psd", "psb": reader = PSDComposite(url: url)
        case "tif", "tiff": reader = TIFFRaster(url: url).flatMap { $0.width * $0.height >= ownTIFFPixels ? $0 : nil }
        default: reader = nil
        }
        guard let reader,
              let source = source ?? CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (props?[kCGImagePropertyOrientation] as? Int ?? 1) == 1 ? reader : nil
    }

    /// A layered 8-bit RGB PSD/PSB whose stored composite isn't the picture (version info says so), drawn from its
    /// layers (`PSDCompositor.photoshop`) with its longest side `longest(full size)`, in the file's ICC profile or
    /// sRGB. Nil for any other file, and when drawing fails (then ImageIO decodes it, and keeps it until it changes
    /// when the file is damaged). A `display` decode of a canvas too large to hold draws at the largest size it may
    /// (`maxPixels`, and `budgetPixels` for what the render holds at once); any other decode (batch, Save As) draws
    /// at the size asked, or throws when that is over 4 × `PSDCompositor.maxPixels`.
    private static func layerComposite(_ url: URL, display: Bool, longest: (CGSize) -> Int) throws -> CGImage? {
        guard ["psd", "psb"].contains(url.pathExtension.lowercased()), PSDComposite(url: url) == nil,
              // Version info's "has real merged data" byte, read before the layers: most files have the picture stored.
              psdResource(url, 1057).map({ $0.count >= 5 && $0[4] == 0 }) == true else { return nil }
        if let failed = failedReads.withLock({ $0[url] }), failed == fileStamp(url) { return nil }
        do {
            guard let layers = try PSDLayers(url: url), !layers.hasRealComposite, !layers.nodes.isEmpty else { return nil }
            let side = longest(CGSize(width: layers.width, height: layers.height))
            // ImageIO would show another picture, without fills or adjustments, so a canvas too large draws smaller on
            // screen; batch and Save As keep every pixel or fail.
            let compositor = try PSDCompositor.photoshop(layers)
            let pixels = Double(layers.width * layers.height), limit = Double(PSDCompositor.maxPixels)
            var scale = Double(side) / Double(max(layers.width, layers.height))
            if display { scale = min(scale, (min(limit, Double(compositor.budgetPixels)) / pixels).squareRoot()) }
            guard scale * scale * pixels <= 4 * limit else { throw DecodeError.unreadable(url) }
            let image = try compositor.render(scale: scale)
            guard let drawn = image.makeCGImage() else { throw OwnDecodeError.corrupt }
            let space = psdResource(url, 1039).flatMap { CGColorSpace(iccData: $0 as CFData) }.flatMap { $0.model == .rgb ? $0 : nil }
            return space.flatMap { drawn.copy(colorSpace: $0) } ?? drawn
        } catch let error as DecodeError {
            throw error
        } catch is OwnDecodeError {
            readerFailed(url)
            return nil
        } catch {
            // The file couldn't be opened or read this time: it gets the layers again next time.
            return nil
        }
    }

    /// A PSD/PSB's image resource `id` (1039 the ICC profile), nil without one or when the resources can't be followed.
    private static func psdResource(_ url: URL, _ id: Int) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url), let end = try? file.seekToEnd() else { return nil }
        defer { try? file.close() }
        func read(_ offset: Int, _ count: Int) -> [UInt8]? {
            guard count >= 0, offset >= 0, offset <= Int(end) - count, (try? file.seek(toOffset: UInt64(offset))) != nil,
                  let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        }
        func be(_ b: ArraySlice<UInt8>) -> Int { b.reduce(0) { $0 << 8 | Int($1) } }
        guard let modeLength = read(26, 4).map({ be($0[...]) }), let length = read(30 + modeLength, 4).map({ be($0[...]) }),
              let resources = read(34 + modeLength, length) else { return nil }
        var r = 0
        while r + 12 <= resources.count {
            let sizeAt = r + 6 + (1 + Int(resources[r + 6]) + 1) & ~1
            guard sizeAt + 4 <= resources.count else { return nil }
            let size = be(resources[sizeAt ..< sizeAt + 4])
            guard sizeAt + 4 + size <= resources.count else { return nil }
            if be(resources[r + 4 ..< r + 6]) == id { return Data(resources[sizeAt + 4 ..< sizeAt + 4 + size]) }
            r = sizeAt + 4 + (size + 1) & ~1
        }
        return nil
    }

    /// Files whose whole picture the own reader failed on (ImageIO, which tolerates more, showed them), by
    /// `fileStamp`: their zooms decode whole steps through ImageIO instead of parts the reader can't read.
    private static let failedReads = OSAllocatedUnfairLock<[URL: Date?]>(initialState: [:])

    private static func readerFailed(_ url: URL) {
        let stamp = fileStamp(url)
        failedReads.withLock { $0[url] = stamp }
    }

    /// The file's modification date: a file written again gets the reader again.
    private static func fileStamp(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// `reader`'s whole picture, its longest side `longest` (at most its own), the short side in proportion, at least 1.
    private static func decode(_ reader: any RegionReader, longest: Int) throws -> CGImage {
        let long = max(reader.width, reader.height), side = min(max(longest, 1), long)
        func scaled(_ short: Int) -> Int { max(1, Int((Double(short) * Double(side) / Double(long)).rounded())) }
        let size = reader.width >= reader.height
            ? PixelSize(width: side, height: scaled(reader.height)) : PixelSize(width: scaled(reader.width), height: side)
        return try reader.decode(size: size)
    }

    /// Whether an embedded thumbnail of `thumb` may stand in for an image of `image` (both upright) at
    /// `side`: it covers the side and its short side is the image's aspect within 2 % or 1 px (no letterbox
    /// bars; ImageIO's own decode rounds the short side to a whole pixel).
    static func acceptsEmbedded(_ thumb: PixelSize, image: PixelSize, side: Int) -> Bool {
        guard thumb.width > 0, thumb.height > 0, image.width > 0, image.height > 0 else { return false }
        let landscape = thumb.width >= thumb.height
        let (long, short) = landscape ? (thumb.width, thumb.height) : (thumb.height, thumb.width)
        let expectedShort = landscape ? Double(long) * Double(image.height) / Double(image.width)
                                      : Double(long) * Double(image.width) / Double(image.height)
        return long >= min(side, max(image.width, image.height))
            && abs(Double(short) - expectedShort) <= max(1, 0.02 * expectedShort)
    }

    /// An 8-bit display decode drawn into `colorSpace` (see `decode`); anything else unchanged.
    public static func inColorSpace(_ image: CGImage, _ colorSpace: CGColorSpace?) -> CGImage {
        guard let colorSpace, image.bitsPerComponent == 8, image.colorSpace != colorSpace else { return image }
        return redrawn(image, width: image.width, height: image.height, in: colorSpace) ?? image
    }

    /// `inColorSpace` in row bands on all cores: a 100 % part of a huge picture is ~100 MB to convert.
    static func inColorSpaceInBands(_ image: CGImage, _ colorSpace: CGColorSpace?) -> CGImage {
        guard let colorSpace, image.bitsPerComponent == 8, image.colorSpace != colorSpace else { return image }
        let (width, height) = (image.width, image.height)
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let info = (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: info),
              let data = context.data else { return inColorSpace(image, colorSpace) }
        let bytesPerRow = context.bytesPerRow, bands = min(height, ProcessInfo.processInfo.activeProcessorCount * 2)
        let failed = OSAllocatedUnfairLock(initialState: false)
        // Each band draws its rows of the picture into its rows of the one buffer.
        nonisolated(unsafe) let base = data
        DispatchQueue.concurrentPerform(iterations: bands) { band in
            let y0 = band * height / bands, rows = (band + 1) * height / bands - y0
            guard let part = image.cropping(to: CGRect(x: 0, y: y0, width: width, height: rows)),
                  let rowsContext = CGContext(data: base + y0 * bytesPerRow, width: width, height: rows, bitsPerComponent: 8,
                                              bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: info)
            else { return failed.withLock { $0 = true } }
            rowsContext.draw(part, in: CGRect(x: 0, y: 0, width: width, height: rows))
        }
        guard !failed.withLock({ $0 }), let banded = context.makeImage() else { return inColorSpace(image, colorSpace) }
        return banded
    }

    /// The longest side to decode an image of `size` at for `screens` (`fitDecodeSize`, or with `exact`
    /// `fitNeededSize`) or for halving step `step`; nil when neither is given.
    static func targetSize(_ size: CGSize, screens: [PixelSize]?, step: Int?, exact: Bool) -> Int? {
        if let step { return stepSize(full: Int(max(size.width, size.height)), step: step) }
        let image = PixelSize(width: Int(size.width), height: Int(size.height))
        return screens.map { exact ? fitNeededSize(image: image, screens: $0) : fitDecodeSize(image: image, screens: $0) }
    }

    /// ImageIO options for an upright display decode whose longest side is at most `maxPixelSize`,
    /// its pixels decoded now rather than at first draw.
    static func thumbnailOptions(maxPixelSize: Int) -> [CFString: Any] {
        [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
    }

    /// A deep SDR display decode (16-bit PNG/TIFF, float TIFF, EXR) at 8 bits: callers treat > 8 bits
    /// as HDR and the cache budget assumes 8. nil if it can't be drawn.
    static func eightBit(_ image: CGImage) -> CGImage? {
        guard image.bitsPerComponent > 8 else { return image }
        return redrawn(image, width: image.width, height: image.height,
                       in: image.colorSpace.flatMap(sdrSpace) ?? CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    private static func decodeFile(_ url: URL, maxPixelSize: Int?, halvingSteps: Bool, screens: [PixelSize]?,
                                   step: Int?, page: Int, hdr: Bool) throws -> CGImage {
        func fit(_ size: CGSize, exact: Bool = false) -> Int? {
            targetSize(size, screens: screens, step: step, exact: exact)
        }
        if let own = OwnDecoders.format(for: url) {
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                // Own decoders resample at any size for the same cost: a halving step would only keep more pixels.
                let limit = own.size(data, page).flatMap { fit($0, exact: true) } ?? maxPixelSize
                let image = try own.decode(data, page, limit)
                return limit.flatMap { scaled(image, longestSide: $0) } ?? image
            } catch {
                throw DecodeError.unreadable(url)
            }
        }
        func longest(_ size: CGSize, exact: Bool) -> Int {
            let full = Int(max(size.width, size.height))
            return fit(size, exact: exact) ?? (halvingSteps ? decodeSize(full: full, target: maxPixelSize ?? full)
                                                            : min(maxPixelSize ?? full, full))
        }
        let display = halvingSteps || screens != nil || step != nil
        if page == 0, let image = try layerComposite(url, display: display, longest: { longest($0, exact: true) }) { return image }
        guard let source = imageSource(url, [kCGImageSourceShouldCache: false]),
              let size = displaySize(of: source, page: page)
        else { throw DecodeError.unreadable(url) }
        // At the size ImageIO would decode (PSD/PSB exact, TIFF at a halving step), so the viewer's fit size
        // doesn't change; a reader failure falls back to ImageIO.
        let target = longest(size, exact: decodesAtExactFit(url))
        if page == 0, let reader = regionReader(url, source: source) {
            if let image = try? decode(reader, longest: target) { return image }
            readerFailed(url)
        }
        var options = thumbnailOptions(maxPixelSize: target)
        let wantsHDR = hdr && supportsHDR && mayBeHDR(source, page: page)
        if wantsHDR { options[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToHDR }
        let fullSide = Int(max(size.width, size.height))
        if wantsHDR, decodesAtExactFit(url), target < fullSide, hasGainMap(source, page: page),
           let image = gainMapScaled(source, page: page, fullSide: fullSide, longest: target) {
            return image
        }
        if halvingSteps, target < fullSide, rendersRAWThroughCoreImage(source), let image = rawScaled(url, fullSide: fullSide, longest: target, hdr: wantsHDR) {
            return image
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, page, options as CFDictionary)
        else { throw DecodeError.unreadable(url) }
        // Display decodes only: batch and Save As keep every bit the file has.
        guard halvingSteps, image.bitsPerComponent > 8 else { return image }
        if wantsHDR, isHDR(image.colorSpace, type: CGImageSourceGetType(source)) {
            // ImageIO gives EXR as 32-bit float; the spec budgets HDR at 16 bits (twice SDR).
            guard image.bitsPerComponent > 16, let space = image.colorSpace, space.model == .rgb else { return image }
            guard let half = redrawn(image, width: image.width, height: image.height, in: space, bitsPerComponent: 16)
            else { throw DecodeError.unreadable(url) }
            return half
        }
        guard let eight = eightBit(image) else { throw DecodeError.unreadable(url) }
        return eight
    }

    /// Whether a decode with ImageIO's HDR request can be HDR: a gain map or more than 8 bits. On an 8-bit
    /// HEIC without a gain map the request doubles the fit decode and gives the same SDR picture.
    static func mayBeHDR(_ source: CGImageSource, page: Int = 0) -> Bool {
        let depth = (CGImageSourceCopyPropertiesAtIndex(source, page, nil) as? [CFString: Any])?[kCGImagePropertyDepth] as? Int
        return (depth ?? 16) > 8 || hasGainMap(source, page: page)  // no depth given: ask, as before
    }

    /// Whether the picture carries an HDR gain map: Apple's, as on iPhone photos, or an ISO one.
    static func hasGainMap(_ source: CGImageSource, page: Int = 0) -> Bool {
        guard #available(macOS 15, *) else { return false }
        return [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap].contains {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, page, $0) != nil
        }
    }

    /// A gain-map picture decoded as HDR at full size, then scaled on the GPU so its longest side is `longest`:
    /// ImageIO applies a gain map slowly while it scales (400–600 ms for a 12 MP iPhone HEIC at fit size,
    /// ~100 ms this way). Packed 10-bit in the decode's own colour space, as ImageIO's scaled decode gives it.
    private static func gainMapScaled(_ source: CGImageSource, page: Int, fullSide: Int, longest: Int) -> CGImage? {
        var options = thumbnailOptions(maxPixelSize: fullSide)
        options[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToHDR
        guard let full = CGImageSourceCreateThumbnailAtIndex(source, page, options as CFDictionary),
              let space = full.colorSpace else { return nil }
        let scale = Double(longest) / Double(max(full.width, full.height))
        let width = max(1, Int((Double(full.width) * scale).rounded()))
        let height = max(1, Int((Double(full.height) * scale).rounded()))
        let scaled = CIImage(cgImage: full).transformed(
            by: CGAffineTransform(scaleX: Double(width) / Double(full.width), y: Double(height) / Double(full.height)),
            highQualityDownsample: true)
        return PipelineRender.hdrContext.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: width, height: height),
                                                       format: .RGB10, colorSpace: space)
    }

    /// Raw formats ImageIO renders at full size before it scales them (1–2.7 GB at its peak for 20–50 MP),
    /// where Core Image's scaled render takes a third to half of that and is faster.
    // shortcut: measured on one or two cameras per maker (raw.pixls.us samples); Canon, Nikon and Pentax are
    // already lean through ImageIO (100–250 MB), and DNG renders differently in Core Image (Apple ProRAW);
    // add a type here once a sample of it measures better.
    private static let rawTypesForCoreImage: Set<String> = [
        "com.fuji.raw-image", "com.hasselblad.3fr-raw-image", "com.leica.rwl-raw-image", "com.olympus.or-raw-image",
        "com.panasonic.raw-image", "com.panasonic.rw2-raw-image", "com.sony.arw-raw-image",
    ]

    static func rendersRAWThroughCoreImage(_ source: CGImageSource) -> Bool {
        CGImageSourceGetType(source).map { rawTypesForCoreImage.contains($0 as String) } ?? false
    }

    /// A camera raw rendered by Core Image at the size needed (Fujifilm X-T5, 40 MP: ~0.4 s and 0.9 GB at its
    /// peak instead of ~1.2 s and 2–3 GB), the same picture as ImageIO's within 1–3 per channel. HDR as ImageIO renders it with the HDR request: PQ, packed 10-bit.
    private static func rawScaled(_ url: URL, fullSide: Int, longest: Int, hdr: Bool) -> CGImage? {
        guard let filter = CIRAWFilter(imageURL: url) else { return nil }
        filter.scaleFactor = Float(longest) / Float(fullSide)
        if hdr { filter.extendedDynamicRangeAmount = 1 }
        guard let image = filter.outputImage, !image.extent.isInfinite, !image.extent.isEmpty else { return nil }
        let space = CGColorSpace(name: hdr ? CGColorSpace.itur_2100_PQ : CGColorSpace.displayP3)!
        return PipelineRender.hdrContext.createCGImage(image, from: image.extent.integral, format: hdr ? .RGB10 : .RGBA8,
                                                       colorSpace: space)
    }

    /// PQ/HLG (HDR photos, gain maps), or extended range from a format made for HDR. ImageIO gives
    /// float TIFFs extended range even when every pixel is SDR, so those count as SDR.
    /// shortcut: a float TIFF with real highlights shows clipped, scan its pixels if anyone has such files.
    static func isHDR(_ space: CGColorSpace?, type: CFString?) -> Bool {
        guard let space else { return false }
        if CGColorSpaceUsesITUR_2100TF(space) { return true }
        let hdrFormats = ["com.ilm.openexr-image", "public.radiance"].compactMap { UTType($0) }
        return CGColorSpaceUsesExtendedRange(space)
            && type.flatMap { UTType($0 as String) }.map { t in hdrFormats.contains { t.conforms(to: $0) } } == true
    }

    static func isHDR(_ space: CGColorSpace?) -> Bool {
        space.map { CGColorSpaceUsesITUR_2100TF($0) || CGColorSpaceUsesExtendedRange($0) } ?? false
    }

    /// `space` if an 8-bit RGB context can use it (not extended, not grey/CMYK).
    private static func sdrSpace(_ space: CGColorSpace) -> CGColorSpace? {
        space.model == .rgb && !isHDR(space) ? space : nil
    }

    /// `image` shrunk so its longest side is `longestSide`; nil if it's already that small.
    /// Our own decoders return full size; this brings them to the size ImageIO's would have.
    static func scaled(_ image: CGImage, longestSide: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longestSide > 0, longest > longestSide else { return nil }
        return redrawn(image, longestSide: longestSide, in: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    /// `image` grown so its longest side is `side`, in its own colour space; itself if it's already that large.
    /// A stand-in shown until the real picture arrives (Photos' quick preview can be 64 px wide) fills the same space.
    public static func enlarged(_ image: CGImage, toLongestSide side: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest < side else { return image }
        return redrawn(image, longestSide: side, in: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!) ?? image
    }

    /// `image` drawn so its longest side is `longestSide`, the other in proportion and at least 1.
    private static func redrawn(_ image: CGImage, longestSide: Int, in space: CGColorSpace) -> CGImage? {
        let scale = Double(longestSide) / Double(max(image.width, image.height))
        return redrawn(image, width: max(1, Int((Double(image.width) * scale).rounded())),
                       height: max(1, Int((Double(image.height) * scale).rounded())), in: space)
    }

    /// `image` drawn into an RGB(A) bitmap of the given size and color space: 8-bit, or 16-bit half float.
    private static func redrawn(_ image: CGImage, width: Int, height: Int, in space: CGColorSpace,
                                bitsPerComponent: Int = 8) -> CGImage? {
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let float = bitsPerComponent == 16
            ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: bitsPerComponent, bytesPerRow: 0,
            space: space,
            bitmapInfo: (hasAlpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue | float) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
