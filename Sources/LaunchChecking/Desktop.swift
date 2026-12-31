package import AppKit
import CoreGraphics
package import Foundation
package import ToolSupport

/// A window, whether or not it is on screen: a locked Mac keeps every window off it.
package struct Window: Equatable, Sendable, CustomStringConvertible {
    package let size: CGSize
    package let onScreen: Bool

    package init(size: CGSize, onScreen: Bool) {
        self.size = size
        self.onScreen = onScreen
    }

    package var description: String { "\(size.words) window \(onScreen ? "on screen" : "off screen")" }

    func isAtLeast(_ minimum: CGSize) -> Bool {
        size.width >= minimum.width && size.height >= minimum.height
    }
}

extension CGSize {
    /// Such as "680 by 460". A length that no Int can hold is written as it is, because a crash here would leave the
    /// launched app running.
    var words: String { "\(Self.words(for: width)) by \(Self.words(for: height))" }

    private static func words(for length: CGFloat) -> String {
        Int(exactly: Double(length).rounded(.towardZero)).map { "\($0)" } ?? "\(Double(length))"
    }
}

/// What the launch check needs of the Mac it runs on. Tests use a pretend one.
@MainActor package protocol Desktop {
    associatedtype App: RunningApp

    /// Launches a new copy of the app with these arguments. macOS may instead answer with a copy that is already
    /// running, such as when the app allows only one.
    func launch(_ app: URL, arguments: [String]) async throws -> App
    /// Opens the app again, as a person does from Finder, and returns the copy that answered. That can be a new one,
    /// which then starts with these arguments. A copy that is already running doesn't get them.
    func reopen(_ app: URL, arguments: [String]) async throws -> App
    /// Every process that is running now, even one whose file has been replaced or deleted: the check must know each
    /// copy that it didn't start. It throws when it can't give them all.
    func processes() throws -> Set<pid_t>
    /// The process's ordinary windows, or nil when there is no list to look in.
    func windows(of process: pid_t) -> [Window]?
    /// Whether the display sleeps. macOS then lists windows smaller than they are.
    var isDisplayAsleep: Bool { get }
}

/// This Mac.
package struct MacDesktop: Desktop {
    /// Whether the check gets a window list. The control turns it off, to see that the check then fails.
    private let listsWindows: Bool

    package init(listsWindows: Bool = true) {
        self.listsWindows = listsWindows
    }

    package func launch(_ app: URL, arguments: [String]) async throws -> NSRunningApplication {
        let configuration = quietly()
        // A new copy, so that one that is already open can't answer for it.
        configuration.createsNewApplicationInstance = true
        configuration.arguments = arguments
        return try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    package func reopen(_ app: URL, arguments: [String]) async throws -> NSRunningApplication {
        let configuration = quietly()
        configuration.arguments = arguments
        // Another copy may be running from another place, such as an installed one that opens at login. Left to choose,
        // macOS gives this opening to that copy. So it may go only to a copy that runs from the given path.
        configuration.allowsRunningApplicationSubstitution = false
        return try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    package func processes() throws -> Set<pid_t> { try runningProcesses() }

    /// Windows are told apart by size, because reading their titles needs permission to record the screen, and their
    /// owners and frames don't.
    ///
    /// macOS gives no list outside a desktop session. An empty one counts as none too: a desktop always has windows of
    /// its own, such as the menu bar's, so an empty list shows that nothing could be seen, not that nothing is there.
    package func windows(of process: pid_t) -> [Window]? {
        guard listsWindows,
              let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]],
              !all.isEmpty else { return nil }
        return all.compactMap { window in
            // Ordinary windows are at layer 0. The menu bar, its icons and floating panels have layers of their own.
            guard window[kCGWindowOwnerPID as String] as? pid_t == process,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return Window(size: frame.size, onScreen: window[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
    }

    package var isDisplayAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    /// Opens an app without bringing it forward, listing it among the recent ones or showing an alert when it can't be
    /// opened. An alert would stay on the person's screen, and the check would wait until somebody dismissed it.
    private func quietly() -> NSWorkspace.OpenConfiguration {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        return configuration
    }
}
