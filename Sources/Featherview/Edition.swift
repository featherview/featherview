import SwiftUI

/// What differs between the editions of the app (docs/spec.md "Distribution"). Each is its own small executable
/// (Sources/FeatherviewDirect, Sources/FeatherviewStore) that passes one to `run`; everything else is shared.
@MainActor
public struct Edition {
    /// The app's own updates; nil where a store installs them.
    var updates: (any Updates)?
    /// The sponsor text and link in About.
    var asksForSponsors: Bool

    public init(updates: (any Updates)? = nil, asksForSponsors: Bool = false) {
        self.updates = updates
        self.asksForSponsors = asksForSponsors
    }

    private(set) static var current = Edition()

    /// Starts the app; returns only when it quits.
    public static func run(_ edition: Edition) {
        current = edition
        FeatherviewApp.main()
    }
}

/// An app that updates itself (spec "Updates").
@MainActor
public protocol Updates {
    /// After launch, without costing it time.
    func startLater()
    /// Check for Updates…: at once, and always answers.
    func check()
    /// Settings › "Check for updates automatically".
    func automaticChecks(_ on: Bool)
}
