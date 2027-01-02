import Accessibility
import AppKit
import FeatherviewCore
import FeatherviewPhotos
import Observation
import os

@MainActor @Observable
final class ViewerModel {
    enum Zoom: Equatable {
        case fit
        /// 1 = one image pixel per screen pixel.
        case factor(Double)
        /// Zoom to Width / Height: one side fills the fit area, a factor per image (`factor(for:)`).
        case fillWidth, fillHeight

        init(_ mode: FitMode) {
            switch mode {
            case .fit: self = .fit
            case .width: self = .fillWidth
            case .height: self = .fillHeight
            }
        }

        /// Where a new image, or this zoom chosen on the image shown, starts.
        var start: ZoomStart {
            switch self {
            case .fillWidth: .top
            case .fillHeight: .leading
            case .fit, .factor: .keep
            }
        }

        var isFill: Bool { self == .fillWidth || self == .fillHeight }
    }

    /// Where every new image starts unless Keep Zoom is on (View › Zoom to Fit / Width / Height).
    private static var fitMode: FitMode { FitMode(rawValue: AppSettings.fitMode.value()) ?? .fit }

    var list = ImageList(urls: []) { didSet { updateAvailability() } }
    var image: CGImage? {
        didSet {
            isLeaving = false
            if image == nil { fitImage = nil }
            if compareSession != nil, image !== oldValue { updateAvailability(); updateDifference() }
        }
    }
    /// The fit-size decode of the file and page on screen, for the info panel's histogram (spec: counted from the
    /// screen-size picture); nil while zoomed into one never shown at fit.
    private(set) var fitImage: CGImage?
    var pendingChanges = PendingChanges()
    var pendingTransform: PictureTransform { pendingChanges.transform }
    /// True while a trashed or moved picture fades out before the next one shows.
    private(set) var isLeaving = false
    var errorMessage: String?
    /// True while a folder is being scanned, so the view shows nothing instead of the open hint.
    private(set) var isOpening = false { didSet { updateAvailability() } }
    var showInfo = false
    private(set) var zoom = Zoom(ViewerModel.fitMode)
    /// View › Enlarge Small Images to Fit; the view keeps it in step with the setting.
    var enlargesSmall = AppSettings.enlargeSmall.value()
    /// The zoom the canvas draws `image` at: a new file's reset to the fit mode reaches it with that file's image,
    /// so the picture being left doesn't zoom (or animate) on its way out.
    private(set) var shownZoom = Zoom(ViewerModel.fitMode)
    /// Bumped when a picture arrives (another file or page, or a fit mode chosen): the canvas then places it at
    /// `start` instead of keeping the relative scroll position.
    private(set) var arrival: (id: Int, start: ZoomStart) = (0, .keep)
    /// The file and page `image` shows, for `arrival`.
    @ObservationIgnored var onScreen: (url: URL, page: Int)?
    /// The file and page `show` last decoded for: another one starts in the fit mode unless Keep Zoom is on.
    @ObservationIgnored var showing: (url: URL, page: Int)?
    /// Bumped when the current file changes on disk (rotation), so views reading it refresh.
    private(set) var fileRevision = 0
    /// For the image on screen, read off the main thread: the previous image's until the next one is shown,
    /// then the new one's if it was read ahead, else none until its read lands (never another file's).
    var fileInfo: FileInfo?
    /// Page-0 reads for the image shown and its prefetched neighbours, so a swap sets the info with the image.
    @ObservationIgnored var knownInfo: [URL: FileInfo] = [:]
    /// Bumped when library pictures' names arrive, so titles and grid cells naming them refresh.
    var namesLooked = 0
    /// Library pictures to name in the next lookup off the main thread (`displayName`).
    @ObservationIgnored var namesToLookUp: Set<URL> = []
    @ObservationIgnored var namesTask: Task<Void, Never>?
    /// Fit-size decodes of the image shown and its neighbours, also in `cache`: one swaps in with the
    /// position, in one update. Awaiting the cache actor would draw a frame in between (≈15 ms).
    @ObservationIgnored var ready: [URL: CGImage] = [:]

    /// The scale the image is shown at, from its full pixel size (not the screen-size decode).
    var zoomPercent: Int? {
        if case .factor(let factor) = zoom { return ZoomSteps.percent(factor) }
        guard let size = fileInfo?.pixelSize ?? unsavedSize else { return nil }
        let factor = self.factor(for: size) ?? fitFactor(for: size)
        return ZoomSteps.percent(factor)
    }

    /// The factor fit mode shows an image of `size` (its full pixel size) at.
    private func fitFactor(for size: CGSize) -> Double {
        ZoomSteps.fitFactor(image: size, view: viewSize, displayScale: displayScale, enlarge: enlargesSmall)
    }

    /// The zoom factor an image of `size` (its full pixel size) shows at; nil at fit, which decodes at fit size.
    func factor(for size: CGSize) -> Double? {
        switch zoom {
        case .fit: nil
        case .factor(let factor): factor
        case .fillWidth: ZoomSteps.fillFactor(image: size, view: viewSize, displayScale: displayScale, mode: .width)
        case .fillHeight: ZoomSteps.fillFactor(image: size, view: viewSize, displayScale: displayScale, mode: .height)
        }
    }

    /// Stored, and set only when a value flips: buttons reading `list` would all re-evaluate on every image.
    private(set) var availability = ViewerAvailability()
    private func updateAvailability() {
        let new = ViewerAvailability(ViewerState(
            hasCurrent: list.current != nil, isHolding: list.isHolding, isOpening: isOpening,
            index: list.index, count: list.urls.count, pageCount: pageCount, frameCount: player.frameCount,
            isGrid: isGrid, gridSelectionCount: gridSelection.count,
            isComparing: compareSession != nil, compareFailed: compareSession?.errorMessage != nil,
            compareDecoded: image != nil && compareSession?.image != nil,
            showsDifference: compareSession?.showsDifference == true, isSlideshow: slideshow != nil,
            hasUnsaved: unsaved != nil, hasFolder: folder != nil, pastEnd: AppSettings.pastEndBehavior,
            desktopCanShow: list.current.map(ImageFormats.desktopCanShow) == true, isLibrary: isLibrary))
        if new != availability { availability = new }
        if isAnimation != (player.frameCount > 1) { isAnimation.toggle() }
    }
    /// An animation shows: ⌥→ / ⌥← step its frames, the page items and buttons say "frame". Set only when it flips.
    private(set) var isAnimation = false
    /// Plays the animation on screen; the canvas shows its frames after the model's image (frame 0).
    let player = AnimationPlayer(colorSpace: ViewerModel.launchSpace)
    /// The viewer area, kept up to date by the view; fit-mode zoom steps start from it.
    var viewSize = CGSize.zero {
        // A fill factor follows the window: a new halving step re-decodes.
        didSet { if viewSize != oldValue, zoom.isFill { setZoom(zoom) } }
    }
    var displayScale = 2.0
    /// Brings this model's window back if it was closed. Only the main viewer sets it (AppDelegate):
    /// an extra window opening a file must not raise or reopen the main one.
    var revealWindow: () -> Void = {}

    /// Opens viewer windows for files from Finder; every window's view installs the openers.
    static let windows = ViewerWindows()
    /// The main viewer, owned here, not by a view, so a file from Finder starts decoding before any window exists.
    static let main: ViewerModel = {
        let viewer = ViewerModel()
        viewer.revealWindow = { ViewerModel.windows.revealMain() }
        return viewer
    }()
    /// The viewer the user last worked in, for ⌘O and "Use Viewer's Folder" from the batch window;
    /// the main one until another is used, and again once that one's window closes.
    static let lastActive = LastUsed(fallback: main)

    /// A folder opened directly that has no images: the view says so, ← / → still leave it.
    var emptyFolder: URL? { didSet { updateAvailability() } }
    /// Shown past either end of the folder (spec "Moving past the end of a folder").
    private let chooserSession = ChooserSession()
    var chooser: FolderChooser? { chooserSession.chooser }
    /// Also true while the chooser's first listing runs, so keys go to it and Esc cancels it.
    var isChooserOpen: Bool { chooserSession.isOpen }
    /// Image counts of the chooser's folders, filled in off the main thread as they are counted.
    private(set) var chooserCounts: [URL: Int] = [:]
    private var countTask: Task<Void, Never>?
    /// Page of a multi-page TIFF, 0-based; `pageCount` is 1 for every other file.
    private(set) var page = 0
    private(set) var pageCount = 1 { didSet { updateAvailability() } }
    /// F7 / F8: which panel is open, if any.
    var destinationPanel: FileOperation?
    var slots = DestinationSlots(defaults: .standard)
    /// Rename (F2): the field shows in the title, or in a sheet with the toolbar hidden or in full screen (ViewerModel+Rename).
    var renaming = false
    var renamingInSheet = false
    /// The file the field renames: the image shown when F2 was pressed, even if another one shows by the time it commits.
    @ObservationIgnored var renamingURL: URL?
    /// A rename being committed: losing focus while Return's commit waits must not commit twice.
    @ObservationIgnored var renameBusy = false
    /// ⌘N's image from the clipboard, not saved yet; it covers `coveredList`, which shows again once it's left.
    var unsaved: CGImage? {
        didSet {
            updateAvailability()
            // Arrivals or a Refresh held back while it covered the list (ViewerModel+Follow).
            if unsaved == nil, pendingRescan { pendingRescan = false; followsNewFiles ? folderChanged() : refreshFolder() }
        }
    }
    var coveredList: ImageList?
    /// Every viewer, so quitting can ask about each unsaved image.
    static let all = NSHashTable<ViewerModel>.weakObjects()
    /// View › Sort By: each listed file's value for `sortValuesKey`, read off the main thread (ViewerModel+Sort).
    @ObservationIgnored var sortValues: [URL: SortValue] = [:]
    @ObservationIgnored var sortValuesKey = SortKey.name
    /// The order the list is in, or is being re-sorted into: a window that missed a change re-sorts when it comes back.
    @ObservationIgnored var sortedOrder = SortOrder.finder
    /// The re-sort running (Date Taken after an open, a new sort order); the next open cancels it.
    @ObservationIgnored var sortTask: Task<Void, Never>?
    /// View › Follow New Files: per window, off at launch, not stored (ViewerModel+Follow).
    var followsNewFiles = false { didSet { if followsNewFiles != oldValue { watchFolder() } } }
    @ObservationIgnored var folderWatch: FolderWatch?
    /// Waits for the newest arrival to be complete before showing it; the next change or open cancels it.
    @ObservationIgnored var followTask: Task<Void, Never>?
    /// A change came while an unsaved image covered the list: rescanned once it's left.
    @ObservationIgnored var pendingRescan = false

    /// Fit mode decodes to fit every screen, per axis (rounded up to a halving step): enough for any window,
    /// less memory than full size.
    /// shortcut: screens are read at launch; a display plugged in later decodes for the old set, re-read on
    /// `NSApplication.didChangeScreenParametersNotification` if that comes up.
    let screens = PixelSize.screens(NSScreen.screens.map { ($0.frame.size, $0.backingScaleFactor) })
    /// Display decodes come in the colour space of the window's screen (`screenChanged`), so Core Animation doesn't
    /// convert each image on the main thread (~30–60 ms for 12 MP). The main screen's until the window has one.
    @ObservationIgnored private(set) var screenSpace = ViewerModel.launchSpace
    private static let launchSpace = NSScreen.main?.colorSpace?.cgColorSpace
    /// Every display decode of this viewer runs here: nearest the image shown first, stale ones dropped (`focusDecodes`).
    private let decodes = DecodeQueue()
    /// Counts opens, so a superseded open's scan can't refocus the newer one's decodes (checked under the lock).
    private let openCount = OSAllocatedUnfairLock(initialState: 0)
    /// File › Open from Photos…: the sheet shows (PhotosAlbumSheet).
    var showsPhotos = false
    /// The library's albums as the sheet last listed them, for album names (`displayName`).
    @ObservationIgnored var photosAlbums: [PhotosAlbumRow] = []
    /// The status bar's iCloud sentences, per library picture (each shown while its picture is current).
    private(set) var cloudNotes = PhotosCloudNotes()
    /// A drop waiting for its promised files; a newer drop or any open supersedes it.
    @ObservationIgnored var pendingDrop: Task<Void, Never>?
    let cache: ImageCache
    /// Zoom decodes larger than the fit decode: one kept, and ones nobody waits for any more are skipped.
    /// Zoom steps at or below fit size go in `cache`, as large as fit decodes.
    let fullSizeCache: ImageCache
    /// The way the user last browsed: the neighbours ahead of it are decoded first.
    @ObservationIgnored private var forward = true
    /// The halving step the image on screen was decoded at while zoomed (page 0), with the longest side it was
    /// worked out from (`fileInfo` is still the previous file's until the decode lands); zooming within it decodes nothing.
    @ObservationIgnored private(set) var shownStep: (step: Int, size: CGSize)?
    /// A sharp decode of the part on screen (plus a margin) laid over the enlarged fit picture of a huge one;
    /// `rect` in full-size pixels.
    var region: (image: CGImage, rect: CGRect)?
    /// The halving step parts are decoded at while a huge picture shows zoomed by parts; nil otherwise.
    /// Observed: the canvas smooths the enlarged fit picture under the parts by it.
    var regionStep: Int?
    /// The part asked for and not yet landed (or failed): panning within it asks for nothing new.
    @ObservationIgnored var regionRequest: CGRect?
    /// The canvas's last settled visible rect (full-size pixels) since `show`: the part to ask for once
    /// `regionStep` is set, as the canvas reported it before.
    @ObservationIgnored var lastVisible: CGRect?
    /// Part decodes: one at a time, the newest wins.
    let regionDecodes = LatestWins()
    private var loadTask: Task<Void, Never>?
    /// The page decode running, if any: ImageIO can't stop one, so the next waits for it (see show).
    private var pageDecode: Task<CGImage, Error>?
    var openTask: Task<Void, Never>?
    var rotateTask: Task<Void, Never>?
    /// Rotations not yet done: the grid waits for them, a file being rewritten would give its old picture.
    @ObservationIgnored private var rotations = 0
    /// ⌘C's full-size decodes: ImageIO can't stop one, so they run one at a time and held ⌘C skips the ones in between.
    private let copies = LatestWins()
    /// The one original downloading from iCloud, the picture on screen's (`downloadIfInCloud`).
    private var cloudDownload: (url: URL, task: Task<Void, Never>)?
    /// Read timings with: log stream --level debug --predicate 'subsystem == "net.mynetx.featherview"'
    private static let log = Logger(subsystem: "net.mynetx.featherview", category: "viewer")
    /// When the process started, so the first image's log line covers launch and folder scan too.
    private static let processStart: Date? = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }()
    private var loggedLaunch = false
    /// The running `Navigate` signpost: from show() until the canvas commits `image`, the image shown for `url`.
    @ObservationIgnored private var navigation: (state: OSSignpostIntervalState, url: URL, prefetched: Bool, image: CGImage?)?

    init() {
        cache = ImageCache(capacity: 8, hdr: ImageDecoder.supportsHDR, colorSpace: Self.launchSpace, queue: decodes)
        fullSizeCache = ImageCache(capacity: 1, hdr: ImageDecoder.supportsHDR, colorSpace: Self.launchSpace, queue: decodes)
        chooserSession.onListed = { [weak self] in self?.countImages() }
        chooserSession.allows = { !FolderAccess.isNeeded(for: $0) || Self.allowsFolder($0) }
        Self.all.add(self)
    }

    /// The window's title: the file name, then the counter.
    var title: String { titleCounter.map { "\(titleName) \($0)" } ?? titleName }

    /// The file (or empty folder) name, the folder's in the grid, both names in compare; the toolbar title shows it
    /// in the title font.
    var titleName: String {
        if unsaved != nil { return String(localized: "Untitled") }
        if isGrid, let folder { return displayName(folder) }
        if let compareSession, let current = list.current {
            return CompareText.title(first: displayName(current), second: displayName(compareSession.url))
        }
        return list.current.map(displayName) ?? emptyFolder.map(displayName)
            ?? (isOpening ? openingFile.map(displayName) ?? "" : "Featherview")
    }

    /// The file being opened, named in the title before its image shows; nil for a folder, whose first image
    /// is known only after its scan (the title stays empty meanwhile, rather than reading "Featherview").
    private(set) var openingFile: URL?

    /// "— 1 / 4" (with the page for multi-page files), shown quieter after the name; nil without a position.
    var titleCounter: String? {
        if isGrid { return "— \(GridText.counter(list.urls.count))" }
        // While the folder is listed, or can't be, the position isn't known; "1 / 1" would be wrong.
        guard list.current != nil, !isOpening, !isFolderClosed else { return nil }
        if pageCount > 1 { return String(localized: "— page \(page + 1) / \(pageCount) — \(list.position)") }
        return "— \(list.position)"
    }

    /// The folder being browsed, also when it has no images. It's the path the folder was opened by:
    /// the scanner lists a symlinked folder under its target, and the chooser must go back the way the user came.
    var folder: URL? { openedFolder ?? list.current?.deletingLastPathComponent() ?? emptyFolder }
    /// The opened file's folder couldn't be listed, so the list holds only the file.
    private(set) var wasFolderClosed = false
    private var openedFolder: URL? { didSet { updateAvailability() } }

    private func isFolderPath(_ url: URL) -> Bool {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// A file shows at once; its folder is scanned off the main thread meanwhile, because a big
    /// folder takes longer to list and sort than the image takes to decode.
    /// `keepingCompare`: pane 1 changes folder (a swap or a compare start), pane 2 stays.
    /// `remember`: listed in File › Open Recent (not for browsing into another folder).
    func open(_ url: URL, keepingCompare: Bool = false, remember: Bool = true) {
        pendingDrop?.cancel()
        if guardUnsaved(then: { [weak self] in self?.open(url, keepingCompare: keepingCompare, remember: remember) }) {
            return
        }
        // Gone to by name or from the folder chooser: no open panel has given access to it yet.
        if isFolderPath(url) {
            FolderAccess.restore()
            if FolderAccess.isNeeded(for: url), !Self.allowsFolder(url) { return }
        }
        if remember { RecentFiles.shared.note(url) }
        endSlideshow()
        openTask?.cancel()
        sortTask?.cancel()
        sortValues = [:]
        let order = SortOrder.stored()
        // Date Taken reads every file's header: the list starts in name order and re-sorts after the first image.
        let listOrder = order.readsFileHeaders ? SortOrder.finder : order
        sortedOrder = listOrder
        closeGrid()
        if !keepingCompare { leaveCompare() }
        // Its decode may be dropped by the refocus below; cancelled, it ends quietly instead of showing an error.
        loadTask?.cancel()
        isOpening = true
        closeChooser()
        emptyFolder = nil
        let includeHidden = AppSettings.showHiddenFiles.value()
        let isFolder = isFolderPath(url)
        openingFile = isFolder ? nil : url
        openedFolder = isFolder ? url : url.deletingLastPathComponent()
        if followsNewFiles { watchFolder() }
        if !AppSettings.keepZoom.value() { zoom = Zoom(Self.fitMode) }
        // Off the main actor: at launch the main thread is busy building the window, the decode needn't wait.
        let prefetch: DecodeTarget? = zoom != .fit ? nil : .fit(screens)
        ready = [:]
        knownInfo = [:]
        // The old folder's waiting decodes go; a folder's first image is known only after its scan, which refocuses.
        // Pane 2's file stays in the window: dropped, its decode (a swap asks for it next) would never be asked again.
        let kept = keepingCompare ? compareSession.map { [$0.url] } ?? [] : []
        let opening = openCount.withLock { count in
            count += 1
            decodes.focus((isFolder ? [] : [url]) + kept)
            return count
        }
        // The folder's images, unsorted, with their values for the sort key.
        let scanFolder: @Sendable () throws -> (urls: [URL], values: [URL: SortValue]) = {
            FolderAccess.restore()
            let scanned = try Signposts.poster.withIntervalSignpost("Scan") {
                try FolderScanner.images(around: url, includeHidden: includeHidden, sorted: false)
            }
            return (scanned, ImageSort.values(of: scanned, key: listOrder.key))
        }
        // A folder's first image is known only after its scan, so the scan runs here too, alongside the
        // window build, and its first image starts decoding at once.
        // Also reads the first image's file details while it decodes, so the status bar is complete in the
        // frame that shows the image (read after it, they would wait for the toolbar build at launch).
        let prepare = Task.detached(priority: .userInitiated) { [cache, fullSizeCache, decodes, openCount] () -> (scan: Result<[URL], Error>?, info: FileInfo?, values: [URL: SortValue]) in
            await cache.removeAll()
            await fullSizeCache.removeAll()
            guard isFolder else {
                if let prefetch { await cache.prefetch([url], target: prefetch) }
                return (nil, FileInfo.read(url: url, page: 0), [:])
            }
            let scan = Result { try scanFolder() }
            let (scanned, values) = (try? scan.get()) ?? ([], [:])
            let first = ImageSort.first(scanned, by: listOrder, values: values)
            if let prefetch, let first,
               // Not on the main actor: at launch it is busy building the window, and the decode would wait for it.
               openCount.withLock({ count in
                   guard count == opening else { return false }
                   decodes.focus([first] + kept)
                   return true
               }) {
                await cache.prefetch([first], target: prefetch)
            }
            return (scan.map { ImageSort.sorted($0.urls, by: listOrder, values: values) }, first.map { FileInfo.read(url: $0, page: 0) }, values)
        }
        openTask = Task {
            defer { if !Task.isCancelled { isOpening = false } }
            // prepare is detached: cancelling this task must reach it.
            let (folderScan, firstInfo, folderValues) = await withTaskCancellationHandler { await prepare.value } onCancel: { prepare.cancel() }
            guard !Task.isCancelled else { return }
            if let firstInfo { knownInfo[firstInfo.url] = firstInfo }
            if !isFolder {
                list = ImageList(urls: [url], current: url)
                show()
            }
            do {
                let urls: [URL]
                let values: [URL: SortValue]
                if let folderScan {
                    urls = try folderScan.get()
                    values = folderValues
                } else {
                    (urls, values) = try await Task.detached(priority: .userInitiated) {
                        let (scanned, values) = try scanFolder()
                        return (ImageSort.sorted(scanned, by: listOrder, values: values), values)
                    }.value
                }
                guard !Task.isCancelled else { return }
                let parent = url.deletingLastPathComponent()
                wasFolderClosed = !isFolder && urls.count == 1
                    && (FolderAccess.isNeeded(for: parent) || FolderAccess.isRefused(parent))
                list = ImageList(urls: urls, current: url)
                sortValues = values
                sortValuesKey = listOrder.key
                if order.readsFileHeaders { applySortOrder() }
                if isFolder {
                    emptyFolder = urls.isEmpty ? url : nil
                    if urls.isEmpty { leaveCompare() }  // the chooser keeps comparing; an empty list ends it
                    show()
                } else if zoom == .fit, prefetchesNeighbors {
                    // The folder is listed: the title's position and the status bar needn't wait for the neighbours.
                    isOpening = false
                    // show() ran before the neighbours were known; calling it again could restart the decode.
                    let neighbors = focusDecodes()
                    // After the image shown: huge neighbours decode on every core and would slow it several times.
                    _ = try? await cache.image(for: url, target: .fit(screens))
                    guard !Task.isCancelled else { return }
                    await cache.prefetch(neighbors, target: .fit(screens))
                    guard !Task.isCancelled else { return }
                    await fillReady(neighbors, screens: screens)
                }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = String(localized: "Can't open \(displayName(url))")
            }
        }
        // Only now: shown earlier, the view sees no image and !isOpening and builds the toolbar (~150 ms) first.
        revealWindow()
    }

    /// File › Open from Photos…: browses the album like a folder, from its newest picture for Library, Recents and
    /// the media types, else its first. Listed off the main thread; not noted in Open Recent, never watched or sorted.
    /// `showing`: the album opens at this picture while it has it (a swap); `keepingCompare` as for `open`.
    func openPhotos(album: String, showing: URL? = nil, keepingCompare: Bool = false) {
        pendingDrop?.cancel()
        if guardUnsaved(then: { [weak self] in self?.openPhotos(album: album, showing: showing, keepingCompare: keepingCompare) }) {
            return
        }
        endSlideshow()
        openTask?.cancel()
        sortTask?.cancel()
        sortValues = [:]
        // The album's own order: a Sort By change while it shows has nothing to re-sort.
        sortedOrder = .stored()
        followsNewFiles = false
        closeGrid()
        if !keepingCompare { leaveCompare() }
        loadTask?.cancel()
        isOpening = true
        closeChooser()
        emptyFolder = nil
        openingFile = nil
        openedFolder = PhotosLocation.albumURL(album)
        if !AppSettings.keepZoom.value() { zoom = Zoom(Self.fitMode) }
        ready = [:]
        knownInfo = [:]
        // Pane 2's picture stays in the window, as in `open`.
        let kept = keepingCompare ? compareSession.map { [$0.url] } ?? [] : []
        openCount.withLock { count in
            count += 1
            decodes.focus(kept)
        }
        openTask = Task {
            defer { if !Task.isCancelled { isOpening = false } }
            await cache.removeAll()
            await fullSizeCache.removeAll()
            do {
                // Nonisolated async: PhotoKit's fetch runs off the main thread.
                let (urls, kind) = try await PhotosLibrary.shared.list(album)
                guard !Task.isCancelled else { return }
                list = ImageList(urls: urls, current: PhotosLocation.start(urls, kind: kind, keeping: showing))
                if urls.isEmpty {
                    emptyFolder = openedFolder
                    leaveCompare()  // as in `open`: an empty list ends it
                }
                show()
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = String(localized: "Can't open \(displayName(PhotosLocation.albumURL(album)))")
            }
        }
        revealWindow()
    }

    /// A file just saved into the folder joins the list at its sorted place, the current image stays (an empty folder
    /// gets the file). Named under the list's folder URL, as the panel may give a symlinked or /private form.
    func addToList(saved: URL) async {
        guard let base = list.urls.first?.deletingLastPathComponent() ?? folder, ImageFormats.isDecodable(saved),
              saved.deletingLastPathComponent().resolvingSymlinksInPath().path == base.resolvingSymlinksInPath().path
        else { return }
        let saved = base.appendingPathComponent(saved.lastPathComponent, isDirectory: false)
        let scan = openTask
        await readSortValues(for: [saved])
        // An open while the values were read has the newer list.
        guard openTask == scan else { return }
        if list.isEmpty {
            list = ImageList(urls: [saved], current: saved)
            emptyFolder = nil
        } else {
            relist(list.urls + [saved])
        }
    }

    func next() {
        if guardUnsaved(then: { [weak self] in self?.show() }) { return }
        guard !isGrid else { return }
        if asksForFolder(then: { [weak self] in self?.next() }) { return }
        forward = true
        if slideshow != nil { return slideshowStep(forward: true) }
        if list.next() { show() } else { pastEnd(forward: true) }
    }

    func previous() {
        if guardUnsaved(then: { [weak self] in self?.show() }) { return }
        guard !isGrid else { return }
        if asksForFolder(then: { [weak self] in self?.previous() }) { return }
        forward = false
        if slideshow != nil { return slideshowStep(forward: false) }
        if list.previous() { show() } else { pastEnd(forward: false) }
    }
    /// Home / End: nothing during a slideshow, a shuffled round has no first or last.
    func first() {
        guard slideshow == nil else { return }
        if guardUnsaved(then: { [weak self] in self?.first() }) { return }
        list.first(); show()
    }
    func last() {
        guard slideshow == nil else { return }
        if guardUnsaved(then: { [weak self] in self?.last() }) { return }
        list.last(); show()
    }
    /// Random Image: nothing during a slideshow (its own order), in the grid or over an unsaved image.
    func randomImage() {
        guard slideshow == nil, !isGrid, unsaved == nil else { return }
        var generator = SystemRandomNumberGenerator()
        if list.selectRandom(using: &generator) { show() }
    }

    func setZoom(_ zoom: Zoom) {
        var needsReload = (zoom == .fit) != (self.zoom == .fit)
        self.zoom = zoom
        shownZoom = zoom
        // Past the decoded step the image shows enlarged (drawn at its full size) until the next step lands.
        if !needsReload, page == 0, let shownStep, let factor = self.factor(for: shownStep.size) {
            let full = Int(max(shownStep.size.width, shownStep.size.height))
            needsReload = ImageDecoder.zoomStep(full: full, factor: factor) != shownStep.step
        }
        // A held image is gone from disk: show() would release it and decode the next file at the held page.
        // The unsaved image is full size: no decode.
        if needsReload, !list.isHolding, unsaved == nil {
            show(page: page, keepsPlayer: true)
        } else if slideshow != nil {
            // No re-decode, so no `shown`: the zoomed image still gets a full interval.
            slideshow?.hold(at: .now)
            slideshowChanged()
        }
    }

    private func pastEnd(forward: Bool) {
        // While the folder is scanned the list isn't complete yet: its end isn't the folder's end.
        guard !isOpening else { return }
        switch AppSettings.pastEndBehavior {
        case .stop: break
        case .loop:
            guard !list.isEmpty else { break }
            if forward { list.first() } else { list.last() }
            show()
        case .folderChooser:
            // An album has no neighbouring folders: Stop.
            guard !isLibrary, let folder else { break }
            let includeHidden = AppSettings.showHiddenFiles.value()
            chooserCounts = [:]  // folders may have changed since the last chooser
            chooserSession.start(folder: folder, includeHidden: includeHidden)
        }
    }

    /// Chooser keys: ↑ ↓ select, → / Space enter, ← up, Return opens, Esc cancels.
    func chooserMove(_ delta: Int) { chooserSession.move(delta) }
    func chooserEnter() { chooserSession.enter() }
    func chooserUp() { chooserSession.up() }
    func chooserOpen() { chooserSession.open { [weak self] in self?.open($0, keepingCompare: true, remember: false) } }
    func closeChooser() {
        countTask?.cancel()
        chooserSession.close()
    }

    /// Counts the listed folders' images one by one, off the main thread; a big folder takes a while.
    private func countImages() {
        countTask?.cancel()
        guard let chooser else { return }
        let folders = chooser.entries.map(\.url).filter { chooserCounts[$0] == nil && !FolderAccess.isNeeded(for: $0) }
        let includeHidden = AppSettings.showHiddenFiles.value()
        countTask = Task {
            for folder in folders {
                let count = await Task.detached(priority: .utility) {
                    FolderTree.imageCount(in: folder, includeHidden: includeHidden)
                }.value
                guard !Task.isCancelled else { return }
                chooserCounts[folder] = count
            }
        }
    }

    /// ⌥→ / ⌥←: pages of a multi-page TIFF, frames of an animation; nothing past either end, nor on a held (removed) image.
    func nextPage() {
        guard !list.isHolding, !framesHeldForDifference else { return }
        if player.frameCount > 1 { player.step(forward: true) } else if page + 1 < pageCount { page += 1; show(page: page) }
    }
    func previousPage() {
        guard !list.isHolding, !framesHeldForDifference else { return }
        if player.frameCount > 1 { player.step(forward: false) } else if page > 0 { page -= 1; show(page: page) }
    }

    /// G: pauses or plays the animation shown.
    func toggleAnimation() {
        guard !framesHeldForDifference else { return }
        player.togglePlaying()
    }
    /// The difference is made from frame 0: pane 1 stays on it while the difference shows.
    private var framesHeldForDifference: Bool { player.frameCount > 1 && compareSession?.showsDifference == true }

    /// The system's "Play animated images" changed: the animation shown follows it.
    func animatedImagesSettingChanged() {
        if player.frameCount > 1, player.isPlaying != AXAnimatedImagesEnabled() { player.togglePlaying() }
    }

    /// Settings › Viewer › zoom step, 10 % by default (×1.1).
    private var zoomMultiplier: Double { 1 + Double(max(AppSettings.zoomStepPercent.value(), 1)) / 100 }
    func zoomIn() { zoom(by: zoomMultiplier) }
    func zoomOut() { zoom(by: 1 / zoomMultiplier) }

    /// View › Zoom to Fit / Width / Height (0, 2, 3): every new image starts in it from now on, and the image
    /// shown goes to it, at its start edge.
    func setFitMode(_ mode: FitMode) {
        if let session = secondLeads {
            let size = session.info?.pixelSize
            return setSecondZoom(size.map { mode == .fit ? .fit : .factor(ZoomSteps.fillFactor(
                image: $0, view: viewSize, displayScale: displayScale, mode: mode)) } ?? .fit, session)
        }
        AppSettings.fitMode.set(mode.rawValue)
        setZoom(Zoom(mode))
        arrival = (arrival.id + 1, zoom.start)
    }

    /// A zoom step, or a pinch step. From fit or a fill mode, steps from the scale the image is shown at, which
    /// needs its full pixel size.
    func zoom(by multiplier: Double) {
        if let session = secondLeads {
            let shown: Double? = if case .factor(let factor) = session.ownZoom { factor } else {
                session.info?.pixelSize.map { fitFactor(for: $0) }
            }
            if let shown { setSecondZoom(.factor(ZoomSteps.step(shown, by: multiplier)), session) }
            return
        }
        if case .factor(let factor) = zoom {
            setZoom(.factor(ZoomSteps.step(factor, by: multiplier)))
            return
        }
        if let unsavedSize {
            let shown = factor(for: unsavedSize) ?? fitFactor(for: unsavedSize)
            return setZoom(.factor(ZoomSteps.step(shown, by: multiplier)))
        }
        guard let url = list.current else { return }
        func step(from size: CGSize?) {
            let shown = size.map { factor(for: $0) ?? fitFactor(for: $0) } ?? 1
            setZoom(.factor(ZoomSteps.step(shown, by: multiplier)))
        }
        // Page 0's prefetched read; while a rotation or flip is pending it still has the old orientation.
        if page == 0, pendingChanges.changes.isEmpty, let size = knownInfo[url]?.pixelSize { return step(from: size) }
        let from = zoom
        Task {
            let page = page
            let size = await Task.detached { ImageDecoder.displaySize(of: url, page: page) }.value
            guard zoom == from, list.current == url else { return }
            step(from: size)
        }
    }

    /// 1 and View › Actual Size.
    func actualSize() {
        if let session = secondLeads { return setSecondZoom(.factor(1), session) }
        setZoom(.factor(1))
    }

    /// Shows `list.current` (page 0 unless `page` is given), then prefetches its neighbours so
    /// arrow keys feel instant. `keepsPlayer`: a zoom change, whose animation goes on at the new decode target.
    func show(page: Int = 0, keepsPlayer: Bool = false) {
        // Work queued before T (a Trash, a move, a rotation) lands behind the grid; leaving it shows the image.
        guard !isGrid else { return }
        stopCloudDownload(keeping: list.current)
        // First: no frame of the file shown so far may land on the next one's canvas.
        if !keepsPlayer || player.url != list.current {
            player.stop(showing: player.url == list.current ? image : nil)
            updateAvailability()
        }
        loadTask?.cancel()
        endNavigation("superseded")
        // Guarded: a mutation of `list` re-evaluates everything that reads it.
        if list.isHolding { list.release() }
        // The old file's count would let ⌥→ ask a single-page file for page 2; it's read again below.
        // Assigned only when they change: the toolbar reads pageCount and would rebuild its items on every image.
        if page == 0 {
            if self.page != 0 { self.page = 0 }
            if pageCount != 1 { pageCount = 1 }
        }
        guard let url = list.current else {
            image = nil
            errorMessage = nil  // an old file's error would hide the "Open an image" hint
            return
        }
        // Another file or page starts in the fit mode; a zoom change or a rewritten file shows the same one again.
        if showing.map({ $0.url != url || $0.page != page }) ?? true, !AppSettings.keepZoom.value() {
            zoom = Zoom(Self.fitMode)
        }
        showing = (url, page)
        let size: [PixelSize]? = zoom == .fit ? screens : nil
        let neighbors = focusDecodes()
        let started = ContinuousClock.now
        let prefetched = page == 0 && size != nil ? ready[url] : nil
        navigation = (Signposts.poster.beginInterval("Navigate", id: Signposts.poster.makeSignpostID(),
                                                     "\(url.lastPathComponent, privacy: .public)"),
                      url, prefetched != nil, nil)
        if let prefetched { shown(prefetched, url: url, page: page, fit: true, started: started) }
        shownStep = nil
        // Assigned only when they change: each assignment of an observed property redraws the canvas.
        if regionStep != nil { regionStep = nil }
        regionRequest = nil
        lastVisible = nil
        if region != nil { region = nil }
        loadTask = Task {
            // Set while zoomed (page 0): its neighbours are prefetched.
            var zoomed = false
            var target = DecodeTarget.fit(screens)
            do {
                let decoded: CGImage
                if let prefetched {
                    decoded = prefetched
                } else if page > 0 {
                    // shortcut: pages after the first aren't cached or prefetched; cache them if people browse long TIFFs.
                    // One at a time, and one superseded while it waits is skipped: holding ⌥→ on a big TIFF
                    // would otherwise run a full-size decode per key press at once.
                    _ = await pageDecode?.result
                    guard !Task.isCancelled else { return }
                    let space = screenSpace, decodes = decodes
                    let decode = Task.detached(priority: .userInitiated) {
                        try await decodes.run(url) {
                            try ImageDecoder.decode(url, halvingSteps: true, fitting: size, page: page,
                                                    hdr: ImageDecoder.supportsHDR, colorSpace: space)
                        }
                    }
                    pageDecode = decode
                    // A finished decode would otherwise keep its page in memory, outside both caches.
                    defer { if pageDecode == decode { pageDecode = nil } }
                    decoded = try await decode.value
                } else if let size {
                    decoded = try await cache.image(for: url, target: .fit(size))
                } else {
                    let decode = await zoomDecode(url)
                    guard !Task.isCancelled else { return }
                    zoomed = true
                    target = decode.target
                    var cache = decode.cache
                    if case .step(let step) = decode.target, let full = decode.size {
                        shownStep = (step, full)
                        // shortcut: compare panes and a pending rotation or flip decode whole steps (no parts), give them parts if people compare or turn huge pictures.
                        if decode.cache === fullSizeCache, showsParts(full, step: step) {
                            let readsRegions = await Task.detached { ImageDecoder.readsRegions(url) }.value
                            guard !Task.isCancelled else { return }
                            // Again after the wait: a compare, turn or flip started meanwhile decodes the whole step.
                            if readsRegions, showsParts(full, step: step) {
                                // A whole-step decode from a compare or turn just left isn't needed any more.
                                await fullSizeCache.remove(url)
                                // The fit picture shows enlarged until the visible part's decode lands over it.
                                regionStep = step
                                if let lastVisible { visibleRectChanged(lastVisible) }
                                target = .fit(screens)
                                cache = self.cache
                            }
                        }
                    }
                    decoded = try await cache.image(for: url, target: target)
                }
                guard !Task.isCancelled else { return }
                if prefetched == nil { shown(decoded, url: url, page: page, fit: size != nil, started: started) }
                if page == 0 { play(url, target: target, first: decoded) }
                // Read again unless the prefetch's read is still current: our own rewrites drop it, and a stat
                // catches an app that changed the file elsewhere (the folder watch sees only entries come and go).
                // Not awaited, so the prefetch below doesn't wait for a file read (slow on network or USB disks).
                let known = page == 0 ? knownInfo[url] : nil
                Task {
                    let info = await Task.detached {
                        if let known, known.isCurrent { return known }
                        return FileInfo.read(url: url, page: page)
                    }.value
                    if page == 0 { knownInfo[url] = info }
                    // A slower read for another page of this file may finish last. Unchanged: no second redraw.
                    if info.isFor(list.current, page: self.page), info != fileInfo { fileInfo = info }
                }
                // Not awaited either, and only for TIFFs: a cached image swaps in without another file read.
                if page == 0, ImageFormats.mayHavePages(url) {
                    Task {
                        let count = await Task.detached { ImageDecoder.pageCount(of: url) }.value
                        if list.current == url, pageCount != count { pageCount = count }
                    }
                }
            } catch is CancellationError {
                return  // the queue dropped the decode: another image or folder took its place, not a bad file
            } catch {
                guard !Task.isCancelled else { return }
                endNavigation("failed")
                if var slideshow, case .skip(let next) = slideshow.decodeFailed(url) {
                    self.slideshow = slideshow
                    slideshowChanged()
                    if let next { return go(to: next) }
                }
                fileInfo = nil
                image = nil  // pageCount stays: one bad page mustn't hide the file's other pages
                errorMessage = String(localized: "Can't open \(displayName(url))")
            }
            if let size, page == 0, prefetchesNeighbors {
                await cache.prefetch(neighbors, target: .fit(size))
                // A rotation may have dropped ready[url] meanwhile: this task's image is the unrotated one.
                guard !Task.isCancelled else { return }
                let wanted = Set(neighbors + [url])
                knownInfo = knownInfo.filter { wanted.contains($0.key) }
                ready = ready.filter { wanted.contains($0.key) }
                if let image, list.current == url { ready[url] = image }
                await fillReady(neighbors, screens: size)
            } else if zoomed, prefetchesNeighbors {
                // ±1 (focusDecodes), not ±2 as at fit: zoomed images are large. Each at its own step, and only into `cache` when
                // that step is within its own fit size: a larger neighbour would break the cache's memory budget.
                // shortcut: steps above fit size (fullSizeCache, one image) prefetch nothing, give it room if browsing at 100 % is common.
                let wanted = Set(neighbors + [url])
                knownInfo = knownInfo.filter { wanted.contains($0.key) }
                // Fit decodes, read only at fit: step decodes replace them in `cache`, so kept here they'd sit outside its budget.
                ready = [:]
                for neighbor in neighbors {
                    let decode = await zoomDecode(neighbor)
                    guard !Task.isCancelled else { return }
                    if decode.cache === cache { await cache.prefetch([neighbor], target: decode.target) }
                }
            }
        }
    }

    /// Tells `decodes` what is wanted now and returns the neighbours to prefetch: the image shown, then ±2 at fit,
    /// ±1 zoomed, none in a background window, those ahead of the browsing direction first. Waiting decodes of
    /// other files are dropped, so a held key doesn't leave stale prefetches in front of the image the user stops at.
    @discardableResult
    func focusDecodes() -> [URL] {
        guard let url = list.current else {
            decodes.focus([])
            return []
        }
        let neighbors = !prefetchesNeighbors ? []
            : slideshow?.neighbors(ahead: zoom == .fit ? 2 : 1)
            ?? list.neighbors(radius: zoom == .fit ? 2 : 1, forward: forward)
        // Pane 2's file right after the image shown: a held arrow key never drops its decode.
        decodes.focus([url] + (compareSession.map { [$0.url] } ?? []) + neighbors)
        return neighbors
    }

    /// The kept fit-size decode of the picture on screen, for the info panel's histogram while `fitImage` is nil.
    func keptFit() -> CGImage? {
        onScreen.flatMap { cache.fitPicture($0.url, page: $0.page, screens: screens) }
    }

    /// The halving step to decode zoomed `url` at, for the current factor, and the cache it goes in: `cache`
    /// when that step is no larger than the fit decode, else the one-image `fullSizeCache`. Full size in
    /// `fullSizeCache` when the size can't be read (the decode then reports the file). `size` is the file's pixel size.
    private func zoomDecode(_ url: URL) async -> (target: DecodeTarget, cache: ImageCache, size: CGSize?) {
        let size = await pageZeroInfo(url).pixelSize
        // Read after the wait: setZoom can't re-decode before `shownStep` is set, so it must see the latest factor.
        guard let size, let factor = self.factor(for: size) else { return (.full, fullSizeCache, nil) }
        let pixels = PixelSize(width: Int(size.width), height: Int(size.height))
        let decision = ImageDecoder.zoomDecode(size: pixels, factor: factor, screens: screens,
                                                  exactFit: ImageDecoder.decodesAtExactFit(url))
        return (.step(decision.step), decision.withinFit ? cache : fullSizeCache, size)
    }

    /// `url`'s page-0 info, read and kept in `knownInfo` when missing: a zoomed decode is smaller than the file,
    /// so `shown` needs the file's size with it, or the canvas draws the decode's pixels at the zoom factor.
    /// Never `fileInfo`: `shown` reads only `knownInfo`, and after a rotation `fileInfo` has the old orientation.
    private func pageZeroInfo(_ url: URL) async -> FileInfo {
        if let known = knownInfo[url] { return known }
        let revision = fileRevision
        let info = await Task.detached { FileInfo.read(url: url, page: 0) }.value
        // A rotation while we read makes it stale; it doesn't cancel the caller.
        if fileRevision == revision { knownInfo[url] = info }
        return info
    }

    /// Starts the animation in `url` once its frame 0 (`first`) shows, or moves the running one to `target`.
    private func play(_ url: URL, target: DecodeTarget, first: CGImage) {
        guard ImageFormats.mayAnimate(url) else { return }
        if player.url == url {
            player.retarget(target)
            // The canvas goes on showing the player's frame, so it never commits `first`.
            if player.current != nil { endCommittedNavigation() }
            return
        }
        Task {
            let animation = await Task.detached(priority: .userInitiated) { Animation.read(url) }.value
            // Another file, page or zoom took its place meanwhile.
            guard let animation, list.current == url, page == 0, image === first, player.url == nil, !isGrid else { return }
            // The difference is made from frame 0: playback waits until it's off.
            let differenceShows = compareSession?.showsDifference == true
            if differenceShows, AXAnimatedImagesEnabled() { pausedForDifference = true }
            player.start(url: url, animation: animation, target: target, first: first,
                         playing: AXAnimatedImagesEnabled() && !differenceShows)
            updateAvailability()
        }
    }

    /// Decodes and reads `neighbors` ahead, so a swap to one is synchronous and its status bar complete.
    private func fillReady(_ neighbors: [URL], screens: [PixelSize]) async {
        for neighbor in neighbors {
            // A rotation while we wait would make what we read stale; it doesn't cancel this task.
            let revision = fileRevision
            var decoded = ready[neighbor]
            if decoded == nil { decoded = try? await cache.image(for: neighbor, target: .fit(screens)) }
            guard !Task.isCancelled else { return }
            var info = knownInfo[neighbor]
            if info == nil { info = await Task.detached { FileInfo.read(url: neighbor, page: 0) }.value }
            guard !Task.isCancelled else { return }
            guard fileRevision == revision else { continue }
            // Stored together: a swap to an image without its info would keep the previous file's in the bar.
            knownInfo[neighbor] = info
            ready[neighbor] = decoded
        }
    }

    /// A library picture shown from Photos' local preview (`start`, a fit decode): its original downloads from iCloud,
    /// then it shows again (if still current) from the original, and the info panel reads it anew. Without a
    /// connection the preview stays and the status bar says so. Only the picture on screen downloads: showing
    /// another one, the grid or closing the window stops it (`stopCloudDownload`).
    private func downloadIfInCloud(_ url: URL, start: Bool) {
        if cloudDownload?.url == url { return }
        stopCloudDownload()
        guard start, PhotosLocation.isLibrary(url) else { return }
        // Weak: a closed window's model mustn't wait for PhotoKit.
        let task = Task { [weak self] in
            guard await ViewerModel.settled(url), PhotosLibrary.shared.isInCloud(url) else { return }
            self?.cloudNotes.started(url)
            do {
                try await PhotosLibrary.shared.download(url)
                // Stopped while the result hopped back here: the picture isn't on screen any more.
                try Task.checkCancellation()
                self?.cloudNotes.arrived(url)
                await self?.forgetDecodes(of: url)
                if !Task.isCancelled, let self, list.current == url { show() }
            } catch is CancellationError {
                // Unless the picture was shown again meanwhile: its new download has the note now.
                if let self, cloudDownload?.url != url { cloudNotes.cancelled(url) }
            } catch {
                if let self { cloudNotes.failed(url, name: displayName(url)) }
            }
            // A cancelled task's slot already went to whatever cancelled it.
            if !Task.isCancelled { self?.cloudDownload = nil }
        }
        cloudDownload = (url, task)
    }

    /// Stops the iCloud download unless it is `url`'s: it belongs to the picture on screen.
    private func stopCloudDownload(keeping url: URL? = nil) {
        guard let cloudDownload, cloudDownload.url != url else { return }
        cloudDownload.task.cancel()
        self.cloudDownload = nil
    }

    /// A library picture's current version as a file, fetched from Photos off the main thread; a file as it is.
    /// Nil when the fetch fails, which then says "Can't open IMG_1234.HEIC".
    func operationFile(_ url: URL) async -> URL? {
        guard PhotosLocation.isLibrary(url) else { return url }
        // On GCD: the fetch blocks its thread until Photos has written (or downloaded) the whole original.
        if let file = try? await offPool({ try PhotosLibrary.shared.file(url) }) {
            return file
        }
        errorMessage = String(localized: "Can't open \(displayName(url))")
        return nil
    }

    /// A library picture's fetched current version when that needs no download from iCloud; nil for a file or
    /// when the fetch fails. Blocks, so call it through `offPool`.
    nonisolated static func localFile(_ url: URL) -> URL? {
        guard PhotosLocation.isLibrary(url) else { return nil }
        return try? PhotosLibrary.shared.file(url, network: false)
    }

    /// The info panel's details: a library picture's are read from its fetched file, without a folder (an album has
    /// none) and with the date Photos keeps, not the fetch's. Never downloads from iCloud just for them. Blocks, so
    /// call it through `offPool`.
    nonisolated static func readInfo(_ url: URL) -> ImageInfo {
        guard let file = localFile(url) else { return ImageInfo.read(url) }
        var info = ImageInfo.read(file)
        info.folder = nil
        info.modified = PhotosLibrary.shared.info(url).modified?.formatted(date: .abbreviated, time: .shortened)
        info.created = nil
        return info
    }

    /// Puts a decoded image on screen with its file info, in the same update: the status bar would
    /// otherwise draw without size and date first.
    private func shown(_ decoded: CGImage, url: URL, page: Int, fit: Bool, started: ContinuousClock.Instant) {
        let info = FileInfo.shown(url: url, page: page, known: knownInfo[url], current: fileInfo)
        if info != fileInfo { fileInfo = info }
        if let navigation, navigation.url == url {
            // Already on screen: the canvas commits nothing new, so the wait ends here.
            if image === decoded { endCommittedNavigation() } else { self.navigation?.image = decoded }
        }
        if image !== decoded { pendingChanges.decoded(url) }
        if image == nil || onScreen.map({ $0.url != url || $0.page != page }) ?? true {
            arrival = (arrival.id + 1, AppSettings.keepZoom.value() ? .keep : zoom.start)
        }
        if fit {
            fitImage = decoded
        } else if onScreen.map({ $0.url != url || $0.page != page }) ?? true {
            fitImage = nil
        }
        onScreen = (url, page)
        if shownZoom != zoom { shownZoom = zoom }
        image = decoded
        errorMessage = nil
        downloadIfInCloud(url, start: fit)
        // Starting from a window, the first interval waits for full screen (fullScreenTransitionEnded).
        if slideshow != nil, !waitingForFullScreen {
            slideshow?.shown(url, at: .now)
            slideshowChanged()
        }
        // Measures until the model has the image, not until it is on screen: the `Navigate` signpost covers that.
        let ms = Int(started.duration(to: .now).milliseconds)
        Self.log.debug("show \(url.lastPathComponent, privacy: .public): \(ms) ms")
    }

    /// Called by the canvas once its first image is committed to the screen: launch is measured to here.
    func firstImageDrawn() {
        guard !loggedLaunch, let start = Self.processStart else { return }
        loggedLaunch = true
        let launchMs = Int(Date().timeIntervalSince(start) * 1000)
        Self.log.debug("first image \(launchMs) ms after launch")
        Signposts.poster.emitEvent("FirstImage")
    }

    /// The canvas committed `committed` to the screen.
    func imageCommitted(_ committed: CGImage) {
        if let navigation, navigation.image === committed { endCommittedNavigation() }
    }

    private func endCommittedNavigation() {
        endNavigation(navigation?.prefetched == true ? "prefetched: yes" : "prefetched: no")
    }

    private func endNavigation(_ outcome: String) {
        guard let navigation else { return }
        Signposts.poster.endInterval("Navigate", navigation.state, "\(outcome, privacy: .public)")
        self.navigation = nil
    }

    /// Runs `body` after the frame being built now is committed (Core Animation commits it before the run
    /// loop sleeps), so slow work in `body` doesn't hold that frame back.
    static func afterFrame(_ body: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max) { _, _ in
            DispatchQueue.main.async { body() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// Only the viewer in use prefetches neighbours: windows in the background keep just what they
    /// show, so many windows (30 files opened from Finder) don't each hold eight decoded images.
    private var prefetchesNeighbors: Bool { ViewerModel.lastActive.current === self }

    /// Called when this viewer's window becomes key: now its neighbours are worth decoding.
    func becameActive() {
        updateAvailability()  // "Past the end of a folder" may have changed in Settings
        // View › Sort By may have changed while this window was closed (its onChange didn't run).
        if sortedOrder != .stored() { applySortOrder() }
        // Pane 2's file may have been trashed or moved in Finder meanwhile; a library picture has no path to check.
        if let compareSession, compareSession.errorMessage == nil, !PhotosLocation.isLibrary(compareSession.url),
           !FileManager.default.fileExists(atPath: compareSession.url.path) {
            secondFailed(compareSession, url: compareSession.url)
        }
        guard zoom == .fit, !list.isEmpty else { return }
        let neighbors = focusDecodes()
        Task { await cache.prefetch(neighbors, target: .fit(screens)) }
    }

    /// What Trash, F7 / F8 and B act on: the grid's selection, else the viewed image (not a held one, already gone).
    var operationTargets: [URL] {
        if isGrid { return gridSelection }
        guard let url = list.current, !list.isHolding else { return [] }
        return [url]
    }

    /// ⌘⌫ / ⌦: the viewed image, or the grid's selection.
    func moveCurrentToTrash() {
        if asksForFolder(then: { [weak self] in self?.moveCurrentToTrash() }) { return }
        trash(operationTargets)
    }

    /// Queued behind rotations: one still running would write a file back after it was trashed. Each file on its own:
    /// one that can't be trashed doesn't stop the rest.
    func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let previous = rotateTask
        let scan = openTask
        rotateTask = Task {
            await previous?.value
            await scan?.value  // the scan's list would bring the files back
            let listed = Set(list.urls)
            let urls = urls.filter(listed.contains)  // ⌘⌫ pressed twice before this ran
            guard !urls.isEmpty else { return }
            if urls.contains(where: PhotosLocation.isLibrary) {
                // Photos' own prompt confirms, once for all; Cancel throws and nothing changes.
                do {
                    try await PhotosLibrary.shared.delete(urls)
                } catch {
                    if !PhotosLibrary.isCancel(error) {
                        errorMessage = PhotosText.cantDelete(name: urls.count == 1 ? displayName(urls[0]) : nil)
                    }
                    return
                }
                return await removeFromList(urls)
            }
            let withSidecars = AppSettings.moveSidecars.value()
            // Off the main thread: on a network or slow disk, trashing can take seconds.
            let (trashed, failed) = await Task.detached(priority: .userInitiated) {
                var trashed: [URL] = [], failed: [URL] = []
                for url in urls {
                    do {
                        let sidecars = withSidecars ? Sidecars.files(for: url) : []
                        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                        // shortcut: a sidecar that can't be trashed stays behind silently; report it if users ask.
                        for sidecar in sidecars { try? FileManager.default.trashItem(at: sidecar, resultingItemURL: nil) }
                        trashed.append(url)
                    } catch {
                        failed.append(url)
                    }
                }
                return (trashed, failed)
            }.value
            await removeFromList(trashed)
            if !failed.isEmpty { errorMessage = GridText.trashFailed(failed, name: failed.first.map(displayName)) }
        }
    }

    /// Several files leave the list; in the grid the cell after the last of them is selected (the one before it at
    /// the end), and the grid leaves when none are left. The grid's selection goes in one pass: one list update,
    /// so the grid reloads once, however many files there are.
    private func removeFromList(_ urls: [URL]) async {
        guard isGrid, slideshow == nil, compareSession == nil else {
            for url in urls { await removeFromList(url) }  // the viewer's one file, with hold, slideshow, compare
            return
        }
        guard !urls.isEmpty else { return }
        let removed = Set(urls)
        let focus = GridSelection.focusAfterRemoval(urls: list.urls, removed: removed)
        gridSelection = focus.map { [$0] } ?? []
        gridFocus = focus
        RecentFiles.shared.reload()
        ready = ready.filter { !removed.contains($0.key) }
        let caches = [cache, fullSizeCache] + (thumbnails.map { [$0.cache] } ?? [])
        await Task.detached(priority: .userInitiated) {
            for cache in caches { for url in urls { await cache.remove(url) } }
        }.value
        let wasCurrent = list.current.map(removed.contains) ?? false
        list.remove(removed)
        if wasCurrent {
            if list.isEmpty { emptyFolder = openedFolder ?? urls[0].deletingLastPathComponent() }
            show()
        }
        if list.isEmpty { viewFromGrid(nil) }
    }

    /// After Trash or a move: the image leaves the list. With "show the next image" on (default) the
    /// next one shows; off, the removed image stays until the next key, which then shows the one after it.
    private func removeFromList(_ url: URL) async {
        RecentFiles.shared.reload()
        ready[url] = nil
        await dropDecodes(of: url)
        let wasCurrent = list.current == url
        let wasLast = list.index == list.urls.count - 1
        // A slideshow decides what shows: the next in play order, never held.
        var slideshowNext: URL?
        if slideshow != nil { slideshowNext = slideshow?.remove(url) }
        // The grid has no image to hold: its selection moves on instead.
        let hold = slideshow == nil && !isGrid && wasCurrent && !wasLast && !AppSettings.showNextAfterRemoval.value()
        // Held, the removed file stays current, so ⌘⌫, F7 / F8, R / L and Info can't reach the unseen next one.
        list.remove(url, hold: hold)
        if let slideshowNext {
            _ = list.select(slideshowNext)
            slideshowChanged()
        } else if wasCurrent {
            endSlideshow()  // none left in the play order
        }
        if let compareSession, compareSession.url == url { secondFailed(compareSession, url: url) }
        guard wasCurrent, !hold else { return }
        // Keeps the folder known, so the view says it's empty and ← / → still reach the chooser.
        if list.isEmpty {
            emptyFolder = openedFolder ?? url.deletingLastPathComponent()
            leaveCompare()
        }
        // The leaving picture fades out ("gone", not "replaced"); the next one appears hard.
        if image != nil, !isGrid {
            isLeaving = true
            try? await Task.sleep(for: .seconds(Theme.Motion.leave))
        }
        show()
    }

    func showDestinations(_ operation: FileOperation) {
        // A library picture is copied (F8), never moved out of Photos.
        guard !operationTargets.isEmpty, operation == .copy || !isLibrary else { return }
        // A move takes the file out of its folder; a copy only reads it.
        if operation == .move, asksForFolder(then: { [weak self] in self?.showDestinations(operation) }) { return }
        slots = DestinationSlots(defaults: .standard)  // Settings or another window may have changed them
        destinationPanel = operation
    }

    /// F7 / F8 with a slot picked: moves or copies the viewed file, or the grid's selection (and sidecars) there,
    /// each on its own. A copy leaves the viewer as it is; a move removes the files from the list.
    func transfer(to slot: Int) {
        let urls = operationTargets
        guard let operation = destinationPanel, !urls.isEmpty else { return }
        slots = DestinationSlots.update(in: .standard) { $0.lastUsed = slot }
        guard let folder = slots[slot] else { return }
        destinationPanel = nil
        if FolderAccess.isNeeded(for: folder), !Self.allowsFolder(folder) { return }
        if AppSettings.askBeforeMoveCopy.value(), !confirm(operation, urls, folder) { return }
        let withSidecars = AppSettings.moveSidecars.value()
        let previous = rotateTask
        let scan = openTask
        rotateTask = Task {
            await previous?.value
            await scan?.value  // the scan's list would bring the files back
            let listed = Set(list.urls)
            let urls = urls.filter(listed.contains)
            guard !urls.isEmpty else { return }
            let (moved, failed, unfetched) = await offPool {
                var moved: [URL] = [], failed: [URL] = [], unfetched: [URL] = []
                for url in urls {
                    // A library picture (only ever copied) goes as its current version, fetched from Photos.
                    let library = PhotosLocation.isLibrary(url)
                    guard let file = library ? try? PhotosLibrary.shared.file(url) : url else {
                        unfetched.append(url)
                        continue
                    }
                    do {
                        let target = try FileMover.transfer(file, to: folder, operation: operation,
                                                            sidecars: withSidecars && !library ? Sidecars.files(for: url) : [])
                        // A move into the file's own folder leaves it where it is, so it stays in the list.
                        if target != url { moved.append(url) }
                    } catch {
                        failed.append(url)
                    }
                }
                return (moved, failed, unfetched)
            }
            if operation == .move { await removeFromList(moved) }
            if !failed.isEmpty { errorMessage = GridText.transferFailed(failed, name: failed.first.map(displayName), operation: operation, folder: folder) }
            if let url = unfetched.first { errorMessage = String(localized: "Can't open \(displayName(url))") }
        }
    }

    /// S / ⇧⌘S: writes the shown image (its page, upright) in any writable format, then shows the
    /// saved file in its folder if Featherview can read it; otherwise the original stays.
    func saveAs() {
        if unsaved != nil {
            Task { await saveUnsaved(thenOpen: true) }
            return
        }
        guard let url = list.current, !list.isHolding else { return }
        let page = page
        Task {
            // A library picture is saved from its fetched file, starting in Pictures under its original name.
            guard let source = await operationFile(url),
                  let choice = PhotosLocation.isLibrary(url)
                    ? await SavePanel.run(name: source.lastPathComponent, folder: SavePanel.picturesFolder, window: window)
                    : await SavePanel.run(for: url, window: window) else { return }
            let target = choice.url
            let previous = rotateTask
            // Queued behind rotations, like Trash and moves: one still running would give the old image.
            rotateTask = Task {
                await previous?.value
                do {
                    try await offPool {
                        Result { try ImageSaver.save(source, page: page, to: target, as: choice.format, options: choice.options) }
                    }.get()
                    guard ImageFormats.isDecodable(target) else { return }
                    await forgetDecodes(of: target)
                    open(target)
                } catch {
                    errorMessage = String(localized: "Couldn't save \(target.lastPathComponent)")
                }
            }
        }
    }

    /// After a save that may have replaced a listed file: its old decodes and details go, and the Info panel
    /// reloads even when the path stays the same.
    func forgetDecodes(of url: URL) async {
        knownInfo[url] = nil
        ready[url] = nil
        await dropDecodes(of: url)
        fileRevision += 1
    }

    /// The file's decodes go from the window's caches and the grid's.
    func dropDecodes(of url: URL) async {
        await cache.remove(url)
        await fullSizeCache.remove(url)
        await thumbnails?.cache.remove(url)
    }

    /// Lets the user pick a slot's folder; returns false if they cancelled.
    @discardableResult
    func chooseFolder(for slot: Int) -> Bool {
        guard let slots = Self.chooseFolder(for: slot, in: slots) else { return false }
        self.slots = slots
        return true
    }

    /// The panel for a slot's folder, starting in its current one; the saved slots, nil if the user cancelled.
    static func chooseFolder(for slot: Int, in slots: DestinationSlots) -> DestinationSlots? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = slots[slot]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        FolderAccess.remember(url)
        return DestinationSlots.update(in: .standard) { $0[slot] = url }
    }

    private func confirm(_ operation: FileOperation, _ urls: [URL], _ folder: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = GridText.confirm(urls, name: urls.first.map(displayName), operation: operation, folder: folder)
        alert.addButton(withTitle: operation == .move ? String(localized: "Move") : String(localized: "Copy"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func rotate(_ rotation: Rotation) { change(.rotate(rotation)) }

    func flip(_ flip: Flip) { change(.flip(flip)) }

    /// Rewrites the file off the main thread. Rotations, flips and trashing run one at a time so none is lost.
    func change(_ change: OrientationChange) {
        // A held image is already gone; a library picture changes only in Photos.
        guard let url = list.current, !list.isHolding, !isLibrary else { return }
        if asksForFolder(then: { [weak self] in self?.change(change) }) { return }
        let page = page
        let isRotation = if case .rotate = change { true } else { false }
        pendingChanges.add(change)
        rotations += 1
        // A rotated file shows once the canvas has finished turning the picture, not part-way; a flip shows at once.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let turned = ContinuousClock.now + .seconds(isRotation && !reduceMotion ? Theme.Motion.rotation : 0)
        let previous = rotateTask
        rotateTask = Task {
            defer { rotations -= 1 }
            await previous?.value
            do {
                try await Task.detached(priority: .userInitiated) { try OrientationRotator.apply(url, change, page: page) }.value
                // Only for the file on screen: another one shown meanwhile cleared the changes.
                if list.current == url { pendingChanges.written(url) }
                await dropDecodes(of: url)
                try? await Task.sleep(until: turned)
                knownInfo[url] = nil
                ready[url] = nil
                fileRevision += 1
                if list.current == url { show(page: self.page) }
                if let compareSession, compareSession.url == url {
                    // Pane 2 shows the same file: its picture and size turned too.
                    await compareSession.zoomCache.remove(url)
                    compareSession.change(to: url)
                    compareSession.info = nil
                    showSecond()
                }
            } catch RotateError.notFirstPage {
                dropFailed(url)
                errorMessage = isRotation
                    ? String(localized: "Only page 1 of \(displayName(url)) can be rotated losslessly")
                    : String(localized: "Only page 1 of \(displayName(url)) can be flipped losslessly")
            } catch RotateError.unsupportedFormat {
                dropFailed(url)
                errorMessage = isRotation
                    ? String(localized: "Lossless rotation works with JPEG, HEIC and TIFF only")
                    : String(localized: "Lossless flipping works with JPEG, HEIC and TIFF only")
            } catch {
                dropFailed(url)
                errorMessage = isRotation
                    ? String(localized: "Couldn't rotate \(displayName(url))")
                    : String(localized: "Couldn't flip \(displayName(url))")
            }
        }
    }

    /// Takes back the change that failed, for the file on screen only: another one shown meanwhile cleared them.
    private func dropFailed(_ url: URL) {
        if list.current == url { pendingChanges.failed(url) }
    }

    // MARK: Date taken

    /// The files Adjust Date Taken… acts on and the first one's dates, read off the main thread.
    struct DateSheetState: Identifiable {
        let url: URL
        /// The grid's other selected files: they shift by as much as the first one changes.
        let others: [URL]
        let original: String?
        /// The file's modification date as a wall time, when it has no date taken.
        let fileDate: String?
        var id: URL { url }
        var current: String? { original ?? fileDate }
    }
    var dateSheet: DateSheetState?

    func showAdjustDate() {
        guard availability.canAdjustDate, let url = isGrid ? gridSelection.first : list.current else { return }
        let others = isGrid ? Array(gridSelection.dropFirst()) : []
        let grid = isGrid
        Task {
            let (original, fileDate) = await Task.detached {
                // A stored date the shift can't read counts as none: the others shift from the file date instead.
                let original = DateTaken.original(of: url).flatMap { DateTaken.wallTime($0) == nil ? nil : $0 }
                return (original, original == nil ? DateTaken.fileDate(of: url) : nil)
            }.value
            // The sheet doesn't name its file: not over another one the user moved on to meanwhile.
            guard isGrid == grid, grid ? gridSelection == [url] + others : list.current == url else { return }
            dateSheet = DateSheetState(url: url, others: others, original: original, fileDate: fileDate)
        }
    }

    /// Sets the first file's date taken to `date` and shifts the others by as much, in place and losslessly.
    func adjustDateTaken(to date: String) {
        guard let sheet = dateSheet else { return }
        dateSheet = nil
        let selected = [sheet.url] + sheet.others
        // Without a start date for the first file, the others get the same date.
        let delta = sheet.current.flatMap(DateTaken.wallTime).flatMap { from in
            DateTaken.wallTime(date).map { Int($0.timeIntervalSince(from)) }
        }
        let previous = rotateTask
        // Behind rotations and flips: they swap the same file in.
        rotateTask = Task {
            await previous?.value
            let (count, failures) = await Task.detached(priority: .userInitiated) {
                let urls = DateTaken.distinctFiles(selected)  // resolves links: file access
                var failures: [(url: URL, error: any Error)] = []
                for url in urls {
                    do {
                        var target: String? = date
                        if url != sheet.url, let delta { target = DateTaken.current(of: url).flatMap { DateTaken.shifted($0, by: delta) } }
                        guard let target else { throw DateTakenError.unreadable }
                        try DateTaken.apply(url, date: target)
                    } catch {
                        failures.append((url, error))
                    }
                }
                return (urls.count, failures)
            }.value
            for url in selected { knownInfo[url] = nil }
            fileRevision += 1  // the Info panel reloads
            // The status bar's date: the pixels didn't change, so no decode.
            if !isGrid, let url = list.current, selected.contains(url) {
                let page = page
                let info = await Task.detached { FileInfo.read(url: url, page: page) }.value
                if info.isFor(list.current, page: self.page) { fileInfo = info }
            }
            if let session = compareSession, session.errorMessage == nil, selected.contains(session.url) {
                let url = session.url
                let info = await Task.detached { FileInfo.read(url: url, page: 0) }.value
                if compareSession === session, session.url == url { session.info = info }
            }
            if let focus = gridFocus, selected.contains(focus) { readGridInfo() }
            if failures.count > 1 {
                errorMessage = String(localized: "\(failures.count) files couldn't be changed")
            } else if let failure = failures.first {
                errorMessage = count == 1 && failure.error as? DateTakenError == .unsupportedFormat
                    ? String(localized: "The date taken can be changed in JPEG, HEIC, TIFF and PSD files only")
                    : String(localized: "Can't change the date taken of \(displayName(failure.url))")
            }
        }
    }

    // MARK: Thumbnail grid

    /// T: the grid of the list's thumbnails in place of the image (on), or the focused cell's image (off).
    private(set) var isGrid = false { didSet { updateAvailability() } }
    /// The last cell clicked or moved to: T, Return and double-click view it; the strip shows its details.
    var gridFocus: URL? { didSet { if gridFocus != oldValue { readGridInfo() } } }
    /// The selected cells' files, in list order; set by the grid.
    var gridSelection: [URL] = [] { didSet { updateAvailability() } }
    /// The grid's room between its side margins, for + / − (`ThumbnailSize.stepped`); the grid writes it.
    @ObservationIgnored var gridWidth = 0.0
    /// The focused cell's details for the strip, read off the main thread.
    private(set) var gridInfo: FileInfo?
    @ObservationIgnored private var gridInfoTask: Task<Void, Never>?
    /// Esc's target: the image shown before T.
    @ObservationIgnored private var gridReturn: URL?
    /// Created at the first T, never at launch; dropped when another folder opens or the window closes.
    @ObservationIgnored private var thumbnails: Thumbnails?
    /// The running `GridShow` signpost: from T until the grid's first frame is committed.
    @ObservationIgnored private var gridShow: OSSignpostIntervalState?

    /// The grid's own decodes: a queue wider than the viewer's and a cache of 3 screens of pixels (Decisions 8, 9).
    private struct Thumbnails {
        let queue: DecodeQueue
        let cache: ImageCache
    }

    func toggleGrid() {
        if isGrid { return viewFromGrid(gridFocus) }
        guard availability.canShowGrid else { return }
        if asksForFolder(then: { [weak self] in self?.toggleGrid() }) { return }
        endSlideshow()
        leaveCompare()
        gridShow = Signposts.poster.beginInterval("GridShow", id: Signposts.poster.makeSignpostID())
        if thumbnails == nil {
            let queue = DecodeQueue(width: max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))
            let budget = ThumbnailSize.cacheBudget(screens: screens)
            thumbnails = Thumbnails(queue: queue, cache: ImageCache(capacity: .max, colorSpace: screenSpace,
                                                                    queue: queue, byteBudget: budget))
        }
        loadTask?.cancel()
        stopCloudDownload()
        endNavigation("superseded")
        player.stop()
        gridReturn = list.current
        // Coming back from the grid is a new image: the fit mode, unless Keep Zoom.
        showing = nil
        onScreen = nil
        errorMessage = nil  // the viewed image's error would sit over the cells
        gridFocus = list.current
        gridSelection = list.current.map { [$0] } ?? []
        showInfo = false
        isGrid = true
    }

    /// Return, double-click, T: leaves the grid and shows `url` (the focused cell).
    func viewFromGrid(_ url: URL?) {
        guard isGrid else { return }
        if let url, url != list.current, list.select(url), ready[url] == nil {
            // The image viewed before T would show until this one decodes: another file's picture.
            image = nil
        }
        isGrid = false
        thumbnails?.queue.focus([])  // waiting cell decodes would compete with this image's
        show()
    }

    /// Esc: back to the image shown before T.
    func leaveGridCancelling() { viewFromGrid(gridReturn) }

    /// The window closes: the grid goes, and the image viewed restarts (its decode, its animation) for a reopened window.
    func closeWindow() {
        viewFromGrid(list.current)
        closeGrid()
        stopCloudDownload()
    }

    /// Another file or folder opens: the grid goes, with its thumbnails.
    func closeGrid() {
        isGrid = false
        thumbnails?.queue.focus([])
        thumbnails = nil
        gridFocus = nil
        gridSelection = []
    }

    /// The grid's first frame is on screen.
    func gridDrawn() {
        guard let gridShow else { return }
        Signposts.poster.endInterval("GridShow", gridShow)
        self.gridShow = nil
    }

    /// A kept picture for `url` at `side` or larger, at once (no actor hop), so a cell scrolled back to shows it
    /// in the same frame.
    func shownThumbnail(_ url: URL, side: Int) -> CGImage? {
        guard rotations == 0 else { return nil }
        return thumbnails?.cache.cached(url, target: .thumbnail(side))
    }

    /// A cell's picture, decoded on the grid's queue, longest side at most `side`.
    func thumbnail(_ url: URL, side: Int) async throws -> CGImage {
        if rotations > 0 { await rotateTask?.value }
        guard isGrid, let thumbnails else { throw CancellationError() }
        return try await thumbnails.cache.image(for: url, target: .thumbnail(side))
    }

    /// The cells wanted now, visible first, then ahead (`GridWindow.wanted`): waiting decodes of others are dropped.
    func focusThumbnails(_ urls: [URL]) {
        guard isGrid else { return }  // a cell's late load after leaving would bring its decodes back
        thumbnails?.queue.focus(urls)
    }

    /// Decodes cells ahead of the scroll before they show.
    func prefetchThumbnails(_ urls: [URL], side: Int) {
        guard let cache = thumbnails?.cache, !urls.isEmpty else { return }
        Task { await cache.prefetch(urls, target: .thumbnail(side)) }
    }

    /// B and Batch Convert…: in the grid the selection joins the Batch window's list, in a library album also
    /// the viewed picture (fetched from Photos first); the caller opens the window.
    func batchSelection() {
        let urls = operationTargets
        if urls.contains(where: PhotosLocation.isLibrary) {
            BatchModel.shared.add(library: urls)
        } else if isGrid {
            BatchModel.shared.add(files: urls)
        }
    }

    /// + / −, the View menu's retitled zoom items and a pinch, in the grid: one column fewer or more.
    func stepThumbnails(larger: Bool) {
        guard let size = ThumbnailSize.stepped(width: gridWidth, target: AppSettings.thumbnailSize.value(),
                                               gap: Theme.gridGap, larger: larger) else { return }
        AppSettings.thumbnailSize.set(size)
    }

    private func readGridInfo() {
        gridInfoTask?.cancel()
        // The previous cell's details stay until these are read, as the viewer's do: the strip doesn't blink.
        guard let url = gridFocus else { gridInfo = nil; return }
        gridInfoTask = Task {
            let info = await Task.detached { FileInfo.read(url: url, page: 0) }.value
            if !Task.isCancelled, gridFocus == url { gridInfo = info }
        }
    }

    // MARK: Compare

    /// The second pane while comparing; none exists until compare starts.
    private(set) var compareSession: CompareSession? { didSet { updateAvailability() } }
    /// View › Zoom and Pan in Step (`AppSettings.compareInStep`), read again on each compare start.
    private(set) var compareInStep = true
    /// Pans the two panes in step; exists only while comparing.
    @ObservationIgnored private(set) var compareLink: CompareLink?
    /// The running `CompareShow` signpost: from showSecond() until pane 2's canvas commits `image`.
    @ObservationIgnored private var compareShow: (state: OSSignpostIntervalState, image: CGImage?)?
    /// The difference being made; a newer one replaces any still waiting.
    @ObservationIgnored private let differences = LatestWins()
    /// Pane 1's animation was playing when the difference came on; it plays again when the difference goes.
    @ObservationIgnored private var pausedForDifference = false

    /// Shows `first` in pane 1 (selected in the list, or its folder opened) and `second` in pane 2. Leaves the grid.
    func compare(_ first: URL, with second: URL) {
        endSlideshow()
        if isGrid {
            viewFromGrid(first)
        } else if list.current != first {
            if list.select(first) { show() } else { open(first, keepingCompare: true, remember: false) }
        }
        showInfo = false
        if let compareSession {
            compareSession.change(to: second)
            updateAvailability()
        } else {
            compareInStep = AppSettings.compareInStep.value()
            let session = CompareSession(url: second, zoomCache: ImageCache(
                capacity: 1, hdr: ImageDecoder.supportsHDR, colorSpace: screenSpace, queue: decodes))
            let link = CompareLink(inStep: compareInStep)
            link.onLeader = { [weak session] in session?.leader = $0 }
            compareLink = link
            compareSession = session
            let space = screenSpace
            Task.detached(priority: .utility) { ImageDifference.prepare(colorSpace: space) }
            // Compare panes decode the whole step: pane 1's parts go, its zoom stays.
            if regionStep != nil { show(keepsPlayer: true) }
        }
        focusDecodes()
        showSecond()
    }

    /// File › Compare With…: the second image, chosen beside the current one.
    func showCompareOpenPanel() {
        guard availability.canCompare, let current = list.current else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.directoryURL = isLibrary ? nil : current.deletingLastPathComponent()
        panel.message = CompareText.choose(displayName(current))
        guard panel.runModal() == .OK, let url = panel.url, list.current == current else { return }
        compare(current, with: url)
    }

    /// Opening a file, T, an empty list (and `stopComparing`): pane 1 stays at its zoom, pane 2's decodes go.
    func leaveCompare() {
        guard let compareSession else { return }
        compareSession.task?.cancel()
        endCompareShow("superseded")
        compareLink = nil
        endDifference(compareSession)
        self.compareSession = nil
        focusDecodes()
    }

    /// Esc, Stop Comparing: leaves the compare; pane 1, which decoded the whole step for it, goes back to parts.
    /// The other ways out show something else next.
    func stopComparing() {
        leaveCompare()
        if let shownStep, regionStep == nil, showsParts(shownStep.size, step: shownStep.step) { show(keepsPlayer: true) }
    }

    /// X: the two files change panes; pane 1's opens its folder when it isn't in the list. Zoom stays.
    func swapCompared() {
        guard availability.canSwap, let compareSession, let first = list.current else { return }
        let second = compareSession.url
        // shortcut: a file gone in Finder shows until a swap or the app is reactivated; watch it if users ask.
        guard PhotosLocation.isLibrary(second) || FileManager.default.fileExists(atPath: second.path) else {
            return secondFailed(compareSession, url: second)
        }
        compareSession.change(to: first)
        if list.select(second) {
            show()
        } else if let album = PhotosLocation.album(of: second) {
            // Its album is pane 1's list again; a scan of the disk can't list it.
            openPhotos(album: album, showing: second, keepingCompare: true)
        } else {
            open(second, keepingCompare: true, remember: false)
        }
        showSecond()
    }

    /// Pane 2's zoom: in step, pane 1's factor matched to the second picture's size (`CompareSync`); else its own.
    /// Fit until both pictures' sizes are known.
    var secondZoom: Zoom {
        guard let compareSession else { return .fit }
        guard compareInStep else { return compareSession.ownZoom }
        guard let info = compareSession.info, info.url == compareSession.url, let second = info.pixelSize,
              let fileInfo, fileInfo.isFor(list.current, page: page), let first = fileInfo.pixelSize else {
            // Pane 1's details are the previous file's until its decode lands: pane 2 keeps its zoom meanwhile.
            return compareSession.info?.url == compareSession.url ? compareSession.lastMatched.map { .factor($0) } ?? .fit : .fit
        }
        let factor = self.factor(for: first) ?? fitFactor(for: first)
        let matched = CompareSync.matchedFactor(factor, first: first, second: second)
        compareSession.lastMatched = matched
        return .factor(matched)
    }

    /// View › Zoom and Pan in Step, remembered. On: pane 2 snaps to pane 1's zoom and pan, and pane 1 leads.
    func setCompareInStep(_ on: Bool) {
        AppSettings.compareInStep.set(on)
        // Off: pane 2 keeps the matched zoom it shows and is adjusted from there.
        if !on, compareInStep, let compareSession { compareSession.ownZoom = secondZoom }
        compareInStep = on
        compareLink?.inStep = on
        guard on, let compareLink else { return }
        compareLink.lead(.first)
        showSecond()
        compareLink.follow(.second)
    }

    /// In step off, with pane 2 the one last clicked, scrolled or pinched: zoom keys, 0, 1 and pinch zoom it.
    private var secondLeads: CompareSession? {
        guard let compareSession, !compareInStep, compareSession.leader == .second else { return nil }
        return compareSession
    }

    private func setSecondZoom(_ zoom: Zoom, _ session: CompareSession) {
        session.ownZoom = zoom
        showSecond()
    }

    /// The scale pane 2's picture is shown at, from its full pixel size.
    var secondZoomPercent: Int? {
        switch secondZoom {
        case .factor(let factor): return ZoomSteps.percent(factor)
        case .fit, .fillWidth, .fillHeight:
            guard let size = compareSession?.info?.pixelSize else { return nil }
            return ZoomSteps.percent(fitFactor(for: size))
        }
    }

    /// Decodes pane 2's file for `secondZoom`, off the main thread: at fit size into the viewer's cache (a swap or a
    /// step onto it reuses it), beyond fit into the session's own. Asking again for the decode on its way does nothing.
    func showSecond() {
        guard let compareSession else { return }
        let url = compareSession.url
        var target = DecodeTarget.fit(screens)
        var decodeCache = cache
        if case .factor(let factor) = secondZoom, let info = compareSession.info, info.url == url, let size = info.pixelSize {
            let decision = ImageDecoder.zoomDecode(size: PixelSize(width: Int(size.width), height: Int(size.height)),
                                                   factor: factor, screens: screens,
                                                   exactFit: ImageDecoder.decodesAtExactFit(url))
            if !decision.withinFit {
                target = .step(decision.step)
                decodeCache = compareSession.zoomCache
            }
        }
        if let wanted = compareSession.wanted, wanted.url == url, wanted.target == target { return }
        compareSession.wanted = (url, target)
        compareSession.task?.cancel()
        endCompareShow("superseded")
        compareShow = (Signposts.poster.beginInterval("CompareShow", id: Signposts.poster.makeSignpostID(),
                                                      "\(url.lastPathComponent, privacy: .public)"), nil)
        let started = ContinuousClock.now
        let known = knownInfo[url]
        compareSession.task = Task {
            do {
                let decoded = try await decodeCache.image(for: url, target: target)
                guard !Task.isCancelled else { return }
                var info = compareSession.info?.url == url ? compareSession.info : known
                if info == nil { info = await Task.detached { FileInfo.read(url: url, page: 0) }.value }
                guard !Task.isCancelled else { return }
                // Already on screen: the canvas commits nothing new.
                if compareSession.image === decoded { endCompareShow("shown") } else { compareShow?.image = decoded }
                compareSession.image = decoded
                compareSession.info = info
                compareSession.errorMessage = nil
                updateAvailability()
                updateDifference()
                let ms = Int(started.duration(to: .now).milliseconds)
                Self.log.debug("compare \(url.lastPathComponent, privacy: .public): \(ms) ms")
            } catch is CancellationError {
                // The queue dropped it, not a newer ask: the next one decodes again.
                if !Task.isCancelled {
                    compareSession.wanted = nil
                    endCompareShow("dropped")
                }
            } catch {
                guard !Task.isCancelled else { return }
                secondFailed(compareSession, url: url)
            }
        }
    }

    /// Pane 2's file can't be read (or is gone): it says so, compare stays.
    private func secondFailed(_ session: CompareSession, url: URL) {
        // A decode still on its way would bring the gone file back; `wanted` stays so it isn't asked for again.
        session.task?.cancel()
        endCompareShow("failed")
        session.image = nil
        session.info = nil
        endDifference(session)
        session.errorMessage = String(localized: "Can't open \(displayName(url))")
        updateAvailability()
    }

    /// D: pane 2 shows |first − second| instead of the second picture, or the second picture again.
    func toggleDifference() {
        guard let compareSession else { return }
        if compareSession.showsDifference { return endDifference(compareSession) }
        guard availability.canShowDifference else { return }
        compareSession.showsDifference = true
        updateAvailability()
        pausedForDifference = player.isPlaying
        // The difference is made from frame 0 (the model's image), so pane 1 shows that frame.
        if let image { player.pauseOnFirst(showing: image) }
        updateDifference()
    }

    /// Makes the difference of the two pictures on screen off the main thread. Pane 2 keeps the previous one until
    /// it lands; one made from pictures no longer shown is dropped.
    private func updateDifference() {
        guard let session = compareSession, session.showsDifference, let first = image, let second = session.image else { return }
        let space = screenSpace
        differences.submit { [weak self] in
            let made = await Task.detached(priority: .userInitiated) {
                try? ImageDifference.make(first, second, colorSpace: space)
            }.value
            guard let self, let made, compareSession === session, session.showsDifference,
                  image === first, session.image === second else { return }
            session.difference = made
        }
    }

    /// The difference goes (D again, leaving compare, pane 2 can't open); pane 1's animation plays again.
    private func endDifference(_ session: CompareSession) {
        session.showsDifference = false
        updateAvailability()
        session.difference = nil
        if pausedForDifference, !player.isPlaying, player.frameCount > 1 { player.togglePlaying() }
        pausedForDifference = false
    }

    /// The window is on a screen now, or moved to another: decodes follow its colour space. What's kept in the old one
    /// goes, and the image shown is decoded again (same file, so the zoom stays); the grid's cells shown keep theirs.
    func screenChanged() {
        guard let space = window?.screen?.colorSpace?.cgColorSpace, space != screenSpace else { return }
        screenSpace = space
        player.colorSpace = space
        ready = [:]
        let caches = [cache, fullSizeCache, thumbnails?.cache, compareSession?.zoomCache].compactMap { $0 }
        Task {
            for cache in caches { await cache.setColorSpace(space) }
            guard screenSpace == space else { return }
            show(page: page, keepsPlayer: true)
        }
    }

    /// Pane 2's canvas committed `committed` to the screen.
    func secondCommitted(_ committed: CGImage) {
        if let compareShow, compareShow.image === committed { endCompareShow("shown") }
    }

    private func endCompareShow(_ outcome: String) {
        guard let compareShow else { return }
        Signposts.poster.endInterval("CompareShow", compareShow.state, "\(outcome, privacy: .public)")
        self.compareShow = nil
    }

    // MARK: Slideshow

    enum SlideshowState: Equatable { case playing, paused, finished }
    /// Nil without a slideshow; set only when it changes.
    private(set) var slideshowState: SlideshowState?
    /// The play order and timing; views observe `slideshowState`.
    @ObservationIgnored var slideshow: Slideshow?
    /// Sleeps until the slideshow's `due`, then shows the next image.
    @ObservationIgnored private var slideshowTask: Task<Void, Never>?
    /// Keeps the display awake while the slideshow plays in a visible window.
    @ObservationIgnored private var slideshowActivity: NSObjectProtocol?
    @ObservationIgnored private var windowVisible = true
    /// Started from a window: the first interval counts once full screen is entered.
    @ObservationIgnored private var waitingForFullScreen = false

    /// W (full screen) and ⇧A (in the window): plays the list from the current image; in the grid, from its focused cell.
    func startSlideshow(fullScreen: Bool) {
        if slideshow == nil, asksForFolder(then: { [weak self] in self?.startSlideshow(fullScreen: fullScreen) }) { return }
        if isGrid { viewFromGrid(gridFocus) }
        leaveCompare()
        guard slideshow == nil, Slideshow.mayStart(hasCurrent: list.current != nil, isOpening: isOpening),
              let current = list.listedCurrent else { return }
        slideshow = Slideshow(urls: list.urls, from: current, options: AppSettings.slideshowOptions,
                              seed: .random(in: .min ... .max))
        if Slideshow.waitsForFullScreen(requested: fullScreen, isFullScreen: isFullScreen, hasWindow: window != nil) {
            waitingForFullScreen = true
            toggleFullScreen()
        }
        slideshowChanged()
        // Shown again: its interval starts, and the neighbours prefetched are the play order's.
        guard let first = slideshow?.current else { return }
        if first == list.current { show(page: page, keepsPlayer: true) } else { go(to: first) }  // go(to:) drops a held image
    }

    /// Stops the timer and lets the display sleep again, at once.
    func endSlideshow() {
        guard slideshow != nil else { return }
        slideshow = nil
        waitingForFullScreen = false
        slideshowChanged()
    }

    /// Esc, W, ⇧⌘F during a slideshow: back to the window on the image shown.
    func endSlideshowLeavingFullScreen() {
        endSlideshow()
        if isFullScreen { toggleFullScreen() }
    }

    /// Space: pauses, resumes, or once finished plays a new round from the start.
    func toggleSlideshowPause() {
        guard var slideshow else { return }
        let url = slideshow.togglePause(at: .now)
        self.slideshow = slideshow
        slideshowChanged()
        if let url {
            forward = true
            go(to: url)
        }
    }

    /// View › Slideshow Options changed: applies to the image on screen.
    func slideshowOptionsChanged() {
        guard var slideshow else { return }
        let before = slideshow.neighbors(ahead: 2)
        slideshow.setOptions(AppSettings.slideshowOptions)
        self.slideshow = slideshow
        slideshowChanged()
        // A reshuffle changes what comes next.
        guard zoom == .fit, prefetchesNeighbors, slideshow.neighbors(ahead: 2) != before else { return }
        let neighbors = focusDecodes()
        Task { await cache.prefetch(neighbors, target: .fit(screens)) }
    }

    /// The window finished entering or leaving full screen: a slideshow started from the window starts its first
    /// interval, also when AppKit dropped the toggle (sent while leaving full screen).
    func fullScreenTransitionEnded() {
        guard waitingForFullScreen else { return }
        waitingForFullScreen = false
        // Not on screen yet: `shown` starts it when it is.
        if let url = slideshow?.current, url == list.current, image != nil, errorMessage == nil {
            slideshow?.shown(url, at: .now)
        }
        slideshowChanged()
    }

    /// Minimized, covered or on another Space: animations and the slideshow wait; visible again, the image gets a
    /// full interval.
    func setWindowVisible(_ visible: Bool) {
        player.setVisible(visible)
        guard visible != windowVisible else { return }
        windowVisible = visible
        if visible { slideshow?.hold(at: .now) }
        if slideshow != nil { slideshowChanged() }
    }

    private func go(to url: URL) {
        guard list.select(url) else { return endSlideshow() }  // gone from the list meanwhile
        show()
    }

    private func slideshowStep(forward: Bool) {
        guard var slideshow else { return }
        let url = slideshow.step(forward: forward)
        self.slideshow = slideshow
        slideshowChanged()
        if let url { go(to: url) }
    }

    /// After every change to the slideshow or the window's visibility: state, display sleep, timer.
    private func slideshowChanged() {
        let state: SlideshowState? = slideshow.map { $0.isFinished ? .finished : $0.isPaused ? .paused : .playing }
        if state != slideshowState { slideshowState = state }
        updateAvailability()
        updateActivity()
        slideshowTask?.cancel()
        slideshowTask = nil
        guard windowVisible, let due = slideshow?.due else { return }
        slideshowTask = Task { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.slideshowDue()
        }
    }

    /// Holds the display awake exactly while the slideshow plays in a visible window.
    private func updateActivity() {
        let wanted = slideshowState == .playing && windowVisible
        if wanted, slideshowActivity == nil {
            slideshowActivity = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Slideshow")
        } else if !wanted, let slideshowActivity {
            ProcessInfo.processInfo.endActivity(slideshowActivity)
            self.slideshowActivity = nil
        }
    }

    private func slideshowDue() {
        guard var slideshow else { return }
        let now = ContinuousClock.now
        // A panel, sheet or alert is open: the image stays a full interval more.
        let busy = destinationPanel != nil || window?.attachedSheet != nil || NSApp.modalWindow != nil
        if busy { slideshow.hold(at: now) }
        let next = busy ? nil : slideshow.tick(at: now)
        self.slideshow = slideshow
        slideshowChanged()
        if let next {
            forward = true
            go(to: next)
        }
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .folder]
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            if url.hasDirectoryPath { FolderAccess.remember(url) }
            open(url)
        }
    }

    /// The window showing this model; set by the view. A reopened main window takes the model's Float on Top.
    weak var window: NSWindow? { didSet { window?.level = isFloating ? .floating : .normal } }
    /// Kept up to date by the view from the window's full-screen notifications.
    var isFullScreen = false
    /// Window › Float on Top, per window, not remembered.
    var isFloating = false { didSet { window?.level = isFloating ? .floating : .normal } }
    /// True while the viewer itself or an info panel control has the keyboard, not a text field or selected text beside it;
    /// ⌘C copies the image only then. Kept up to date by the view.
    var hasKeyboardFocus = false

    func toggleFullScreen() {
        window?.toggleFullScreen(nil)
    }

    /// ⌘C: the current image at full resolution, upright, decoded off the main thread; in the grid its selection's files.
    func copyImage() {
        if isGrid { return copyGridSelection() }
        if let unsaved {
            copies.submit {
                guard let data = await Task.detached(priority: .userInitiated, operation: { ClipboardImage.pngData(unsaved) }).value,
                      !Task.isCancelled else { return }
                self.putOnPasteboard(data, name: String(localized: "Untitled"))
            }
            return
        }
        guard let url = list.current, !isGrid else { return }
        let page = page
        let pending = rotateTask  // a rotation still rewriting the file would give the old image
        copies.submit {
            await pending?.value
            guard let source = await self.operationFile(url) else { return }
            do {
                let image = try await Task.detached(priority: .userInitiated) { try ImageDecoder.decode(source, page: page, hdr: false) }.value
                guard !Task.isCancelled else { return }  // a newer ⌘C came in: skip the encode
                guard let data = await Task.detached(priority: .userInitiated, operation: { ClipboardImage.pngData(image) }).value
                else { throw DecodeError.unreadable(url) }
                guard !Task.isCancelled else { return }
                self.putOnPasteboard(data, name: self.displayName(url))
            } catch {
                if !Task.isCancelled { self.errorMessage = String(localized: "Couldn't copy \(self.displayName(url))") }
            }
        }
    }

    /// The pasteboard can still refuse very large data: says so rather than leave it silently empty.
    private func putOnPasteboard(_ png: Data, name: String) {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setData(png, forType: .png) {
            errorMessage = String(localized: "Couldn't copy \(name)")
        }
        ClipboardWatch.shared.recheck()
    }

    /// ⌥1–⌥3: opens the current file in the app set in Settings › Open With. Not in the grid (Decision 13).
    func openWith(_ index: Int) {
        let path = AppSettings.openWith[index].value()
        guard let url = list.current, !path.isEmpty, !isGrid else { return }
        Task {
            do {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: path),
                                                      configuration: NSWorkspace.OpenConfiguration())
            } catch {
                let app = FileManager.default.displayName(atPath: path)
                errorMessage = String(localized: "Can't open \(displayName(url)) with \(app)")
            }
        }
    }

    func showInFinder() {
        guard !isLibrary else { return }
        if isGrid {
            if !gridSelection.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(gridSelection) }
        } else if let url = list.current {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// The grid's selection as files on the clipboard, as Finder's Copy puts them: they paste as files.
    func copyGridSelection() {
        guard !gridSelection.isEmpty else { return }
        let selection = gridSelection
        // Queued like the viewer's ⌘C, so an older one (a library one still fetching) never lands last.
        guard isLibrary else { copies.submit { self.putFiles(selection) }; return }
        // Library pictures go as copies of their fetched files, which quitting would empty; one that can't be
        // fetched says so and copies nothing.
        copies.submit {
            var files: [URL] = []
            for url in selection {
                guard let file = await self.operationFile(url), !Task.isCancelled else { return }
                files.append(file)
            }
            guard let copied = await offPool({ [files] in PhotosFetch.clipboardCopies(of: files) }), !Task.isCancelled else {
                if !Task.isCancelled { self.errorMessage = String(localized: "Couldn't copy \(self.displayName(selection[0]))") }
                return
            }
            self.putFiles(copied)
        }
    }

    private func putFiles(_ files: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(files.map { $0 as NSURL })
    }
}
