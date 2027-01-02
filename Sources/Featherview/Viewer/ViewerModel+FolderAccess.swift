import AppKit
import FeatherviewCore

/// The sandboxed edition shows a picture without a question; the first action that needs its folder asks for it. The
/// direct one asks only for a folder macOS refused, where the list holds nothing but the opened file.
extension ViewerModel {
    /// True when the current picture's folder has to be allowed before it can be listed: until then the list holds only
    /// the opened file, whose position in the folder isn't known.
    var isFolderClosed: Bool {
        guard let folder = list.current?.deletingLastPathComponent(), !isLibrary else { return false }
        return FolderAccess.isNeeded(for: folder) || list.urls.count == 1 && !isOpening && wasFolderClosed
    }

    /// True when the current picture's folder has to be allowed first: allowed, the folder is listed and `action`
    /// runs; cancelled, nothing changes and the next such action asks again.
    func asksForFolder(then action: @escaping @MainActor () -> Void) -> Bool {
        guard let url = list.current, isFolderClosed else { return false }
        // The batch window or another viewer may have got the permission since: then listing it again is enough.
        let folder = url.deletingLastPathComponent()
        if FolderAccess.isNeeded(for: folder) || FolderAccess.isRefused(folder), !Self.allowsFolder(folder) { return true }
        open(url, remember: false)
        Task {
            await openTask?.value
            if list.current == url { action() }
        }
        return true
    }

    /// Asks for `folder` in an open panel already on it, so one click is enough. False when cancelled or when another
    /// folder was chosen (kept for later).
    static func allowsFolder(_ folder: URL) -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = folder
        panel.prompt = String(localized: "Allow")
        // Above the buttons: a line at the panel's top is easily missed.
        panel.accessoryView = folderQuestion(folder.lastPathComponent)
        panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK, let allowed = panel.url else { return false }
        FolderAccess.remember(allowed)
        return !FolderAccess.isNeeded(for: folder) && !FolderAccess.isRefused(folder)
    }

    private static func folderQuestion(_ name: String) -> NSView {
        let title = NSTextField(labelWithString: String(localized: "Allow Featherview to use the folder “\(name)”?"))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.lineBreakMode = .byTruncatingMiddle
        let detail = NSTextField(wrappingLabelWithString: String(localized: "It can then show and change the pictures in it and in all folders inside."))
        detail.isSelectable = false
        let stack = NSStackView(views: [title, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        for line in [title, detail] { line.widthAnchor.constraint(equalToConstant: 460).isActive = true }
        return stack
    }
}
