import Foundation
import Testing
@testable import FeatherviewCore

struct FolderAccessTests {
    private let data = Data([1])

    @Test func aParentReplacesTheFoldersInsideIt() {
        let old = ["/a/b": Data(), "/a/bc": Data(), "/x": Data()]
        #expect(Set(FolderAccess.adding(data, for: "/a", to: old).keys) == ["/a", "/x"])
        #expect(Set(FolderAccess.adding(data, for: "/a/b", to: old).keys) == ["/a/b", "/a/bc", "/x"])
    }

    @Test func aFolderInsideAnAllowedOneIsNotAdded() {
        #expect(FolderAccess.adding(data, for: "/a/b", to: ["/a": Data()]) == ["/a": Data()])
        #expect(FolderAccess.adding(data, for: "/a/b", to: ["/": Data()]) == ["/": Data()])
    }

    @Test func allowingAFolderAgainKeepsTheNewBookmark() {
        #expect(FolderAccess.adding(data, for: "/a", to: ["/a": Data()]) == ["/a": data])
    }

    @Test func outsideTheSandboxNothingIsNeeded() {
        #expect(!FolderAccess.isNeeded(for: URL(fileURLWithPath: "/private/var/root")))
    }

    @Test func onlyAFolderMacOSRefusesAsks() {
        #expect(!FolderAccess.isRefused(FileManager.default.temporaryDirectory))
        #expect(!FolderAccess.isRefused(URL(fileURLWithPath: "/does/not/exist")))
        #expect(!FolderAccess.isRefused(URL(fileURLWithPath: "/private/var/root")))  // another user's, not a refusal
    }

    @Test func theOutputFolderIsAskedForUpToItsPlaceholder() {
        #expect(FolderAccess.fixedPart(ofOutput: "/a/b").path == "/a/b")
        #expect(FolderAccess.fixedPart(ofOutput: "/a/b/{folder}/c").path == "/a/b")
        #expect(FolderAccess.fixedPart(ofOutput: "/a/small {folder}").path == "/a")
        #expect(FolderAccess.fixedPart(ofOutput: "~/Pictures").path == NSHomeDirectory() + "/Pictures")
    }
}
