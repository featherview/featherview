import AppKit
import FeatherviewCore

/// Sandboxed build only: the picture shows without a question; the first action that needs its folder asks for it.
extension ViewerModel {
    /// True when the current picture's folder has to be allowed first. The panel opens on that folder, so one click
    /// is enough; allowed, the folder is listed and `action` runs.
    func asksForFolder(then action: @escaping @MainActor () -> Void) -> Bool {
        guard let url = list.current, !isLibrary else { return false }
        let folder = url.deletingLastPathComponent()
        guard FolderAccess.isNeeded(for: folder) else { return false }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = folder
        panel.prompt = String(localized: "Allow")
        panel.message = String(localized: "Allow Featherview to use this folder, to browse and change its pictures. Allow a folder above it to include all folders inside.")
        guard panel.runModal() == .OK, let allowed = panel.url else { return true }
        FolderAccess.remember(allowed)
        // Another folder than this picture's: kept for later, this one stays closed.
        guard !FolderAccess.isNeeded(for: folder) else { return true }
        open(url, remember: false)
        Task {
            await openTask?.value
            if list.current == url { action() }
        }
        return true
    }
}
