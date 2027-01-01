import AppKit
import FeatherviewCore
import SwiftUI

/// The design tokens of the viewer chrome (docs/DESIGN.md, from the design canvas). Every colour, shadow,
/// radius, size and duration the views use comes from here; values that fit's arithmetic needs live in
/// `CanvasInsets` (FeatherviewCore, tested) and are named here too.
/// Colours carry a dark (Graphite) and a light (Grey) value and resolve by the app's appearance
/// (`AppSettings.appearance`: System, Light or Dark).
enum Theme {
    // MARK: Appearance

    /// Sets the whole app light, dark or back to the system's: every window, its toolbar, title and glass follow.
    @MainActor static func apply(_ mode: AppearanceMode) {
        NSApp.appearance = switch mode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Colours

    /// One colour token: its dark and light value, resolved by the effective appearance.
    static func colour(dark: NSColor, light: NSColor) -> Color { Color(nsColor: dynamic(dark: dark, light: light)) }

    /// The same, for AppKit and Core Animation (resolve a CGColor inside the view's appearance).
    static func dynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    private static func white(_ alpha: CGFloat) -> NSColor { NSColor(white: 1, alpha: alpha) }
    private static func black(_ alpha: CGFloat) -> NSColor { NSColor(white: 0, alpha: alpha) }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    /// Background: Graphite #1C1C20 (the app icon's tile) in dark, Grey #E7E7EC in light; window and area behind the picture.
    static let background = dynamic(dark: rgb(28, 28, 32, 1), light: rgb(231, 231, 236, 1))

    /// Glass fill: toolbar groups, status strip, message boxes (macOS 14/15 tint over the material).
    static let glassFill = colour(dark: rgb(52, 52, 58, 0.55), light: white(0.60))
    /// Glass fill · panel: the info panel, laid over the material at `panelFillOpacity`.
    static let panelFill = colour(dark: rgb(44, 44, 50, 0.62), light: white(0.66))
    /// Glass fill · sheet: folder chooser, Move/Copy to Folder, laid over the material.
    static let sheetFill = colour(dark: rgb(36, 36, 42, 0.66), light: white(0.72))
    static let panelFillOpacity = 0.25
    /// Glass highlight: 1 pt light along the top edge, inset (macOS 14/15 only; the glass draws its own on 26).
    static let glassHighlight = colour(dark: white(0.12), light: white(0.70))
    /// Glass hairline: 1 pt inset outline of the shape (macOS 14/15 only).
    static let glassHairline = colour(dark: white(0.06), light: black(0.06))
    /// Picture hairline: 1 pt, with the E3 shadow, only while the picture fits.
    static let pictureHairline = dynamic(dark: white(0.06), light: black(0.08))

    /// Label · primary: title, row labels, glyphs.
    static let labelPrimary = colour(dark: white(0.85), light: black(0.85))
    /// Label · primary (0.90): panel and sheet titles.
    static let labelTitle = colour(dark: white(0.90), light: black(0.90))
    /// Label · secondary: counter in the title, values, counts.
    static let labelSecondary = colour(dark: white(0.55), light: black(0.55))
    /// Label · strip: status strip text.
    static let labelStrip = colour(dark: white(0.70), light: black(0.65))
    /// Empty-window hint text (secondary 0.70).
    static let labelHint = colour(dark: white(0.70), light: black(0.65))
    /// Label · tertiary: "Empty", footer hints, "end of folder".
    static let labelTertiary = colour(dark: white(0.40), light: black(0.40))
    /// Separator: 1 pt dividers inside capsules.
    static let separator = colour(dark: white(0.14), light: black(0.12))
    /// Separator in the status strip.
    static let stripSeparator = colour(dark: white(0.16), light: black(0.12))
    /// Row separators inside cards.
    static let rowSeparator = colour(dark: white(0.10), light: black(0.08))

    /// Key cap fill, line and text.
    static let keyCapFill = colour(dark: white(0.07), light: black(0.05))
    static let keyCapLine = colour(dark: white(0.14), light: black(0.12))
    static let keyCapText = colour(dark: white(0.70), light: black(0.60))
    /// Text and glyphs on the accent (selected rows, prominent buttons): white on the light mode's brown
    /// (4.8:1), graphite on the dark mode's coral (6.6:1; white there is 2.6:1).
    static let onAccent = colour(dark: rgb(28, 28, 32, 1), light: white(1))
    /// Key cap and small button on an accent (selected) row.
    static let onAccentKeyFill = colour(dark: black(0.14), light: white(0.22))
    static let onAccentButtonFill = colour(dark: black(0.12), light: white(0.20))
    /// Count on an accent row.
    static let onAccentSecondary = colour(dark: rgb(28, 28, 32, 0.70), light: white(0.75))

    /// Toggled pill: behind an active toolbar item (Info while the panel is open).
    static let toggledPill = colour(dark: white(0.12), light: black(0.08))

    /// Small button hairline; grouped-rows card (and the empty hint card) fill and line.
    static let badgeLine = colour(dark: white(0.12), light: black(0.12))
    static let cardFill = colour(dark: white(0.04), light: black(0.04))
    static let cardLine = colour(dark: white(0.06), light: black(0.06))
    /// Info panel histogram: luminance line and its fill; the RGB mode's channel lines; a clip mark with nothing clipped.
    static let histogramLine = accent
    static let histogramFill = accent.opacity(0.14)
    static let histogramChannelRed = Color(nsColor: rgb(255, 105, 105, 0.85))
    static let histogramChannelGreen = Color(nsColor: rgb(110, 225, 140, 0.85))
    static let histogramChannelBlue = Color(nsColor: rgb(120, 170, 255, 0.9))
    static let clipMarkOff = colour(dark: white(0.45), light: black(0.45))
    /// Info panel: exposure tiles; chips (exposure bias, flash, white balance, metering) fill and line.
    static let tileFill = colour(dark: white(0.06), light: black(0.05))
    static let chipFill = colour(dark: white(0.06), light: black(0.04))
    static let chipLine = colour(dark: white(0.10), light: black(0.10))
    /// Keyboard focus ring in the info panel: accent, 2 pt, 1 pt outside the control's shape.
    /// As the system draws it (`keyboardFocusIndicatorColor`): the accent at half opacity.
    static let focusRing = accent.opacity(0.5)
    static let focusRingWidth = 2.0
    static let focusRingOutset = 1.0

    /// Accent: selections and toggled glyphs; the app's AccentColor (feather coral in dark, brown in light).
    static let accent = Color.accentColor

    /// Appearance tiles in Settings: the miniature picture is a dusk landscape, sky over two hills.
    static let previewSky = LinearGradient(colors: [Color(nsColor: rgb(0x8E, 0xB8, 0xF0, 1)), Color(nsColor: rgb(0xC9, 0xB8, 0xF2, 1))],
                                           startPoint: .top, endPoint: .bottom)
    static let previewHillBack = Color(nsColor: rgb(0x6A, 0x86, 0xC8, 1))
    static let previewHillFront = Color(nsColor: rgb(0x3F, 0x5A, 0x9E, 1))
    /// Appearance tile: the miniature window, its selection ring (outside, 3 pt) and the gap between tiles.
    static let previewSize = CGSize(width: 128, height: 82)
    static let previewRing = 3.0
    static let previewGap = 20.0

    /// Full-screen overlay text (Settings › Full Screen): white on a half-black box, 6 pt padding.
    static let overlayText = Color.white
    static let overlayFill = Color.black.opacity(0.5)
    static let overlayPadding = 6.0

    /// Transparent pictures sit on grey and white 8 pt squares.
    static let checkerDark = NSColor(white: 0.8, alpha: 1)
    static let checkerLight = NSColor.white
    static let checkerTile = 8.0

    /// Batch: a selected image row's fill; a finished image's and a failed one's status colour.
    static let batchSelection = Color.accentColor.opacity(0.15)
    static let success = Color.green
    static let failure = Color.red

    /// Feather mark colours, #FFC766 and #FF7A59: the About glow is made from them.
    static let featherStart = rgb(0xFF, 0xC7, 0x66, 1)
    static let featherEnd = rgb(0xFF, 0x7A, 0x59, 1)

    /// About: the icon tile's gradient, and the feather glow behind it (dark 0.26, light 0.45 → 0).
    static let aboutTile = LinearGradient(colors: [Color(nsColor: rgb(0x23, 0x23, 0x2C, 1)), Color(nsColor: rgb(0x10, 0x10, 0x15, 1))],
                                          startPoint: .top, endPoint: .bottom)
    static let aboutGlowStart = colour(dark: featherStart.withAlphaComponent(0.26), light: featherStart.withAlphaComponent(0.45))
    static let aboutGlowMid = colour(dark: featherEnd.withAlphaComponent(0.12), light: featherEnd.withAlphaComponent(0.18))
    /// About: window background, name, captions ("Version", copyright), hairline, tile highlight.
    static let aboutBackground = colour(dark: rgb(0x1F, 0x1F, 0x24, 1), light: rgb(0xEC, 0xEC, 0xEF, 1))
    static let aboutNameColour = colour(dark: white(0.92), light: black(0.90))
    static let aboutCaption = colour(dark: white(0.45), light: black(0.45))
    static let aboutHairline = colour(dark: white(0.08), light: black(0.08))
    static let aboutTileHighlight = Color.white.opacity(0.08)
    static let aboutGlowSize = 280.0
    /// The glow box's top edge in the window (it runs off the top).
    static let aboutGlowTop = -30.0

    // MARK: About (320 wide; padding 56 / 28 / 24 under the close button)

    static let aboutWidth = 320.0
    static let aboutPadding = EdgeInsets(top: 56, leading: 28, bottom: 24, trailing: 28)
    static let aboutTileSize = 128.0
    /// The licence and acknowledgements sheet: 80 columns (their line length) fit without wrapping.
    @MainActor static let aboutTextFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    @MainActor static let aboutTextWidth = 80 * ("0" as NSString).size(withAttributes: [.font: aboutTextFont]).width
    static let aboutTextHeight = 460.0
    static let aboutNameGap = 22.0
    static let aboutTaglineGap = 4.0
    static let aboutVersionGap = 14.0
    static let aboutVersionPadding = EdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7)
    static let aboutFooterTop = 24.0
    static let aboutFooterGap = 10.0
    static let aboutLinkGap = 14.0

    // MARK: Elevation

    /// One shadow layer; `blur` as in the spec (CSS), `alpha` per appearance. Always neutral black.
    struct ShadowLayer: Sendable {
        let y: CGFloat
        let blur: CGFloat
        let dark: CGFloat
        let light: CGFloat
        var colour: Color { Theme.colour(dark: Theme.black(dark), light: Theme.black(light)) }
        /// SwiftUI's radius is about half a CSS blur.
        var radius: CGFloat { blur / 2 }
    }

    /// Elevation E0–E5: a tight contact shadow and a wide ambient one; only the alpha changes per appearance.
    struct Elevation: Sendable {
        let layers: [ShadowLayer]

        /// Flat: key caps, selected rows, toggled pills, badges, separators.
        static let e0 = Elevation(layers: [])
        /// Raised control: switch knobs, light push buttons and pop-ups.
        static let e1 = Elevation(layers: [ShadowLayer(y: 1, blur: 3, dark: 0.30, light: 0.12)])
        /// Floating chrome: toolbar groups, status strip.
        static let e2 = Elevation(layers: [ShadowLayer(y: 1, blur: 2, dark: 0.20, light: 0.06),
                                           ShadowLayer(y: 6, blur: 16, dark: 0.30, light: 0.10)])
        /// Surface in the window: fitted picture, info panel, message boxes.
        static let e3 = Elevation(layers: [ShadowLayer(y: 2, blur: 4, dark: 0.22, light: 0.07),
                                           ShadowLayer(y: 12, blur: 32, dark: 0.34, light: 0.14)])
        /// Sheet: folder chooser, Move to Folder, the About icon tile.
        static let e4 = Elevation(layers: [ShadowLayer(y: 4, blur: 8, dark: 0.26, light: 0.08),
                                           ShadowLayer(y: 20, blur: 48, dark: 0.40, light: 0.18)])
        /// Window: documents the mockups only; the system draws window shadows.
        static let e5 = Elevation(layers: [ShadowLayer(y: 8, blur: 16, dark: 0.28, light: 0.10),
                                           ShadowLayer(y: 32, blur: 72, dark: 0.45, light: 0.22)])
    }

    // MARK: Typography (SF Pro; tabular where numbers change in place)

    /// Window title: 13 Semibold.
    static let windowTitle = Font.system(size: 13, weight: .semibold)
    /// Appearance tile name in Settings; the chosen one semibold in the accent.
    static let previewLabel = Font.system(size: 11)
    static let previewLabelSelected = Font.system(size: 11, weight: .semibold)
    /// Title counter " — n / N": 13 Regular, tabular.
    static let counter = Font.system(size: 13).monospacedDigit()
    /// Status strip: 11 Regular, tabular.
    static let strip = Font.system(size: 11).monospacedDigit()
    /// Key cap: 11 Medium.
    static let keyCap = Font.system(size: 11, weight: .medium)
    /// F7 slot key: 12 Semibold, tabular, in a 22 × 22 square.
    static let slotKey = Font.system(size: 12, weight: .semibold).monospacedDigit()
    /// Panel / sheet title: 15 Semibold.
    static let panelTitle = Font.system(size: 15, weight: .semibold)
    /// Info panel header (file name): 13 Semibold.
    static let panelHeader = Font.system(size: 13, weight: .semibold)
    /// Row label 13 Regular; Medium on a selected row.
    static let row = Font.system(size: 13)
    static let rowSelected = Font.system(size: 13, weight: .medium)
    /// Row value / count: 13 Regular, tabular.
    static let rowValue = Font.system(size: 13).monospacedDigit()
    /// Empty-window hint: 13 Regular.
    static let hintText = Font.system(size: 13)
    /// Hint / caption: 11 Regular (footers, "end of folder").
    static let hint = Font.system(size: 11)
    /// Format badge: 11 Medium.
    static let badge = Font.system(size: 11, weight: .medium)
    /// Info panel (B2-1b-2): format line, place and clip bubble 11; section label 11 Semibold; group title 12
    /// Semibold; rows 12 (values tabular); tile number 14 Semibold, its unit 10; chips 11; mode control 10 Medium;
    /// the Location group's place 13 Semibold.
    static let infoCaption = Font.system(size: 11).monospacedDigit()
    static let infoSection = Font.system(size: 11, weight: .semibold)
    static let infoGroupTitle = Font.system(size: 12, weight: .semibold)
    static let infoRow = Font.system(size: 12)
    static let infoRowValue = Font.system(size: 12).monospacedDigit()
    static let infoTile = Font.system(size: 14, weight: .semibold).monospacedDigit()
    static let infoTileUnit = Font.system(size: 10)
    static let infoChip = Font.system(size: 11).monospacedDigit()
    static let infoSegment = Font.system(size: 10, weight: .medium)
    static let infoPlace = Font.system(size: 13, weight: .semibold)
    /// Error and "No images" message boxes' padding (spec silent).
    static let messagePadding = 8.0
    /// Small button ("Choose…"): 12 Medium.
    static let smallButton = Font.system(size: 12, weight: .medium)
    /// About: name 22 Semibold, tagline 13, small print 11.
    static let aboutName = Font.system(size: 22, weight: .semibold)
    static let aboutTagline = Font.system(size: 13)
    static let aboutSmall = Font.system(size: 11)
    static let aboutVersion = Font.system(size: 11, weight: .medium).monospacedDigit()
    /// Toolbar glyphs: 15 Medium; back/forward 13 Semibold.
    static let toolbarGlyph = Font.system(size: 15, weight: .medium)
    static let chevronGlyph = Font.system(size: 13, weight: .semibold)
    /// Glyph in chooser rows and header: 16.
    static let rowGlyph = Font.system(size: 16)

    // MARK: Metrics (pt)

    /// Between the file name and its counter in the title.
    static let titleGap = 6.0
    /// Width the back / forward capsule takes in the toolbar on macOS 26 (measured): a blank item holds it
    /// until the buttons are built, so the title starts where it stays.
    // shortcut: measured on macOS 26 only, measure again on 14/15 or a new macOS if the title moves when the buttons appear.
    static let backForwardWidth = 66.5
    /// Toolbar items.
    static let toolbarItem = CGSize(width: 36, height: 28)
    /// Status strip: 28 tall, 12 side and 8 bottom inset, 14 inner padding, 12 between items, 1 × 12 separators.
    static let stripHeight = CanvasInsets.stripHeight
    static let stripSideInset = CanvasInsets.stripSideMargin
    static let stripBottomInset = CanvasInsets.stripMargin
    static let stripPadding = 14.0
    static let stripGap = 12.0
    static let stripSeparatorHeight = 12.0
    /// Info panel width and its padding / gap.
    static let infoPanelWidth = CanvasInsets.infoPanelWidth
    static let panelPadding = 16.0
    static let panelGap = 12.0
    /// Info panel (B2-1b-2): rows 32, group headers 36 (glyph, title, summary, chevron 7 apart), sections 10 apart,
    /// histogram 60 tall, small gaps (pin and place, chip glyph and text, histogram label and plot) 4.
    static let infoRowHeightCompact = 32.0
    static let infoGroupHeaderHeight = 36.0
    static let infoGroupHeaderGap = 7.0
    static let infoGap = 10.0
    static let histogramHeight = 60.0
    static let infoSmallGap = 4.0
    /// Exposure tiles (4 per row, 4 apart) and chips (5 apart, padding 3 × 8), inset 2 × 8 in the Camera card.
    static let tileGap = 4.0
    static let tilePadding = EdgeInsets(top: 6, leading: 2, bottom: 5, trailing: 2)
    static let chipGap = 5.0
    static let chipPadding = EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8)
    static let exposurePadding = EdgeInsets(top: 2, leading: 8, bottom: 10, trailing: 8)
    /// Hairlines in the info panel under Increase Contrast.
    static let hairlineContrast = 1.5
    /// Info panel header's side padding; rows' side padding (also the separators' leading inset).
    static let infoHeaderPadding = 4.0
    static let rowPadding = 12.0
    /// Sheet widths.
    static let chooserWidth = 400.0
    static let moveSheetWidth = 480.0
    static let sheetHeaderHeight = 20.0
    static let chooserRowHeight = 40.0
    static let moveRowHeight = 32.0
    /// F7 rows' leading and trailing padding (0 6 0 5).
    static let moveRowLeading = 5.0
    static let moveRowTrailing = 6.0
    static let rowGap = 10.0
    /// Chooser list height before it scrolls (spec silent: 10 rows).
    static let chooserListHeight = 400.0
    /// Footer hints: gap between hints and their 1 × 10 separators.
    static let footerGap = 10.0
    static let footerSeparatorHeight = 10.0
    /// Empty hint card.
    static let emptyCard = CGSize(width: 300, height: 168)
    static let emptyCardPadding = EdgeInsets(top: 24, leading: 28, bottom: 24, trailing: 28)
    static let emptyCardGap = 12.0
    static let featherSize = 44.0
    /// Key caps: auto × 20, padding 3 × 7; footer caps padding 1 × 5; F7 slot keys 22 × 22.
    static let keyCapPadding = EdgeInsets(top: 3, leading: 7, bottom: 3, trailing: 7)
    static let footerKeyCapPadding = EdgeInsets(top: 1, leading: 5, bottom: 1, trailing: 5)
    static let slotKeySize = 22.0
    static let keyCapGap = 6.0
    /// Small button ("Choose…"): 22 tall, 10 side padding.
    static let smallButtonHeight = 22.0
    static let smallButtonPadding = 10.0
    /// Batch card header: the number circle (Format 2, Size 3, Name 4).
    static let batchCardNumber = 20.0
    /// Batch preview: never shorter than this, so tall cards scroll instead of squeezing it; at most its ideal.
    static let batchPreviewMinHeight = 160.0
    static let batchPreviewHeight = 220.0
    /// Batch window footers: the images column's and the settings' bars share one height, so their
    /// dividers and controls line up.
    static let batchBarHeight = 40.0
    /// Thumbnail grid: between cells, between the square and its name, the name line, the picture's inset in the
    /// square, the name capsule's side padding and the size slider in the strip.
    static let gridGap = 12.0
    static let gridNameGap = 4.0
    static let gridNameHeight = 16.0
    static let gridPictureInset = 6.0
    static let gridNamePadding = 6.0
    static let gridSliderWidth = 96.0
    /// Compare: the divider between the two panes.
    static let compareDivider = 1.0
    /// Slideshow capsule in full screen: items 36 × 28 (the toolbar's), 4 apart, 4 padding, 24 above the bottom edge.
    static let slideshowControlsGap = 4.0
    static let slideshowControlsPadding = 4.0
    static let slideshowControlsBottom = 24.0
    @MainActor static let gridName = NSFont.systemFont(ofSize: 11)
    /// The grid's AppKit colours: the same tokens as the SwiftUI ones above.
    static let gridSelected = NSColor(toggledPill)
    static let gridLoading = NSColor(cardFill)
    static let gridLabel = NSColor(labelPrimary)
    static let gridFailedGlyph = NSColor(labelTertiary)
    static let gridOnAccent = NSColor(onAccent)
    /// The app's AccentColor (feather), never the system's.
    static let gridAccent = NSColor(named: "AccentColor") ?? .controlAccentColor
    /// Rename (F2): the field in the title has the title's font and colour, as wide as the name plus its insets.
    @MainActor static let renameFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let renameText = NSColor(labelPrimary)
    static let renameFieldInset = 16.0
    static let renameFieldMinWidth = 60.0
    /// The rename sheet's field (toolbar hidden or full screen).
    static let renameSheetWidth = 320.0

    /// Corner radii, from the outside in.
    enum Radius {
        /// Empty hint card.
        static let card = 18.0
        /// Info panel, chooser, F7 sheet; toolbar capsules are 16 = half their height.
        static let panel = 16.0
        /// Toolbar items, toggled pill, strip (half of 28).
        static let item = 14.0
        /// Settings cards, grouped rows in the info panel.
        static let group = 10.0
        /// Chooser rows.
        static let chooserRow = 9.0
        /// Info panel exposure tiles.
        static let tile = 8.0
        /// Info panel histogram plot and its mode control.
        static let histogram = 6.0
        /// F7 rows.
        static let moveRow = 8.0
        /// Appearance tile in Settings.
        static let preview = 8.0
        /// F7 slot key, small button.
        static let slotKey = 6.0
        /// Key cap.
        static let keyCap = 5.0
        /// Footer key cap, format badge, pop-up chevron square.
        static let small = 4.0
        /// Error and "No images" message boxes (spec silent).
        static let message = 6.0
        /// About icon tile.
        static let aboutTile = 28.8
        /// Thumbnail grid: the selected cell's backdrop and the loading square.
        static let gridCell = 8.0
        /// Slideshow capsule: half of its 36 pt height.
        static let slideshowControls = 18.0
        /// Full-screen overlay text box.
        static let overlay = 4.0
        /// Batch images list: the selected row and the drop outline; a row's thumbnail placeholder.
        static let batchRow = 6.0
        static let batchThumbnail = 3.0
    }

    // MARK: Motion

    enum Motion {
        /// Zoom step (keyboard, buttons, Fit), ease-out, about the cursor; pinch: none.
        static let zoom = 0.12
        /// Rotation, ease-in-out, about the picture centre.
        static let rotation = 0.16
        /// Info panel slide (24 pt from the trailing edge) and fade, with the picture refit; ease-in-out.
        static let panel = 0.18
        static let panelTravel = 24.0
        /// Sheets: in 160 ms (scale 0.97 → 1 + fade), out 120 ms.
        static let sheetIn = 0.16
        static let sheetOut = 0.12
        static let sheetScale = 0.97
        /// Move / Trash: the leaving picture fades out.
        static let leave = 0.06
        /// Bars at rest: out in 200 ms, back in 120 ms; opacity only.
        static let barsOut = 0.2
        static let barsIn = 0.12
        /// Strip text fade when a different file arrives.
        static let stripFade = 0.12
        /// A new window waits at most this long, transparent, for its first image; a slower decode shows it empty.
        static let firstImageWait = 0.25
        /// A grid cell reads its tooltip's file details once the pointer has rested this long, so scrolling reads nothing.
        static let hoverRest = 0.15
        /// Typing a name in a list (Open from Photos): a longer pause starts a new name, as in Finder.
        static let typeSelectPause = 1.0
        /// Histogram curves rising from the baseline when they arrive with the info panel already open, ease-out.
        static let histogramRise = 0.24

        /// The SwiftUI animation for a movement, nil under Reduce Motion.
        static func moving(_ seconds: Double, reduceMotion: Bool) -> SwiftUI.Animation? {
            reduceMotion ? nil : .easeInOut(duration: seconds)
        }

        /// Pure opacity: linear, kept under Reduce Motion.
        static func fade(_ seconds: Double) -> SwiftUI.Animation { .linear(duration: seconds) }
    }
}

extension View {
    /// Applies an elevation level's contact and ambient shadows.
    func elevation(_ level: Theme.Elevation) -> some View { modifier(ElevationShadow(level: level)) }
}

private struct ElevationShadow: ViewModifier {
    let level: Theme.Elevation

    func body(content: Content) -> some View {
        if let contact = level.layers.first, let ambient = level.layers.last, level.layers.count == 2 {
            content.shadow(color: contact.colour, radius: contact.radius, y: contact.y)
                .shadow(color: ambient.colour, radius: ambient.radius, y: ambient.y)
        } else if let layer = level.layers.first {
            content.shadow(color: layer.colour, radius: layer.radius, y: layer.y)
        } else {
            content
        }
    }
}

/// Secondary text in a system `List` row: on the accent of a selected row it takes the row's own text colour,
/// which the system keeps readable there.
struct ListRowSecondary: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        environment.backgroundProminence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.labelSecondary)
    }
}
