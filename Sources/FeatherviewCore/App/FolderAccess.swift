import Foundation

/// In the sandboxed build a file opened from Finder gives access to that file only. The folders the user allowed are
/// kept as security-scoped bookmarks and opened again before the first folder is listed. Outside the sandbox: nothing.
public enum FolderAccess {
    static let key = "allowedFolders"
    public static let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    /// True when the user has to allow `folder` before it can be listed and written to.
    public static func isNeeded(for folder: URL) -> Bool {
        isSandboxed && folder.isFileURL && access(folder.path, R_OK | W_OK) != 0 && errno == EPERM
    }

    /// True when macOS refuses to list `folder`, in or out of the sandbox: "Don't Allow" was chosen in its prompt for
    /// Desktop, Documents, Downloads or a disk. Choosing the folder in an open panel allows it again.
    public static func isRefused(_ folder: URL) -> Bool {
        guard folder.isFileURL else { return false }
        guard let listing = opendir(folder.path) else { return errno == EPERM }
        closedir(listing)
        return false
    }

    /// The part of a batch output path that has to be allowed: up to the first folder named by a placeholder.
    public static func fixedPart(ofOutput path: String) -> URL {
        let parts = (path as NSString).expandingTildeInPath.split(separator: "/").prefix { !$0.contains("{") }
        return URL(filePath: "/" + parts.joined(separator: "/"), directoryHint: .isDirectory)
    }

    /// Reopens the allowed folders, once per run; later calls return at once.
    public static func restore() { _ = restored }

    private static let restored: Void = {
        guard isSandboxed else { return }
        var bookmarks = stored()
        for (path, data) in bookmarks {
            var isStale = false
            // One that doesn't resolve stays: its disk may be back the next time.
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                     relativeTo: nil, bookmarkDataIsStale: &isStale),
                  url.startAccessingSecurityScopedResource() else { continue }
            if isStale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
                bookmarks[path] = nil
                bookmarks[url.path] = fresh
            }
        }
        UserDefaults.standard.set(bookmarks, forKey: key)
    }()

    /// Keeps the access an open panel just gave for `folder`. shortcut: every allowed folder stays open for the whole
    /// run, close unused ones if macOS's limit on open scopes is ever reached.
    public static func remember(_ folder: URL) {
        guard isSandboxed, let data = try? folder.bookmarkData(options: .withSecurityScope) else { return }
        UserDefaults.standard.set(adding(data, for: folder.path, to: stored()), forKey: key)
    }

    /// `folder` covers everything in it, so bookmarks of folders inside it go; one already covered isn't added.
    static func adding(_ data: Data, for folder: String, to bookmarks: [String: Data]) -> [String: Data] {
        guard !bookmarks.keys.contains(where: { contains($0, folder) && $0 != folder }) else { return bookmarks }
        var kept = bookmarks.filter { !contains(folder, $0.key) }
        kept[folder] = data
        return kept
    }

    static func contains(_ folder: String, _ path: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    private static func stored() -> [String: Data] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
    }
}
