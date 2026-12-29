import CoreGraphics
package import Foundation
package import ToolSupport

/// What an app's windows must do. Only a window at least as big as the rule's minimum counts, in points and with its
/// title bar: small auxiliary panels can appear in an app that shows no window.
package enum WindowRule: Equatable, Sendable {
    /// The app opens such a window.
    case required(minimum: CGSize)
    /// The app opens no such window, at its launch or when it is opened again while it runs, as a menu bar app doesn't.
    case forbidden(minimum: CGSize)
}

/// What `check-launch` is asked to do.
package struct Options: Equatable, Sendable {
    package static let usage = """
        Usage: check-launch APP --identifier BUNDLE_ID (--window WIDTHxHEIGHT | --no-window WIDTHxHEIGHT)
                            [--without-window-list]
        Launches a new copy of the built app at APP, checks its windows and quits it. APP can't be in the Applications
        folder.
          --identifier           The bundle identifier the app must have.
          --window               The app must open a window at least this big, in points.
          --no-window            The app must open no window this big or bigger, at its launch or when opened again.
          --without-window-list  For check-launch-control: gives the check no list of windows, so it must fail.
        """

    package var app: URL
    package var identifier: String
    package var rule: WindowRule
    package var withoutWindowList = false

    package init(app: URL, identifier: String, rule: WindowRule) {
        self.app = app
        self.identifier = identifier
        self.rule = rule
    }

    package init(_ arguments: [String]) throws(Failure) {
        var app: String?, identifier: String?, rule: WindowRule?, withoutWindowList = false
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--identifier" where identifier == nil:
                identifier = try Self.value(of: argument, in: &rest)
            case "--window" where rule == nil:
                rule = .required(minimum: try Self.size(argument, in: &rest))
            case "--no-window" where rule == nil:
                rule = .forbidden(minimum: try Self.size(argument, in: &rest))
            case "--without-window-list":
                withoutWindowList = true
            case _ where app == nil && !argument.isEmpty && !argument.hasPrefix("-"):
                app = argument
            default:
                throw Failure("\"\(argument)\" isn't an option, or is one too many.")
            }
        }
        guard let app else { throw Failure("Which app?") }
        guard let identifier else { throw Failure("--identifier is missing.") }
        guard let rule else { throw Failure("Give one window rule, --window or --no-window.") }
        self.init(app: URL(filePath: app), identifier: identifier, rule: rule)
        self.withoutWindowList = withoutWindowList
    }

    private static func value(of option: String, in rest: inout ArraySlice<String>) throws(Failure) -> String {
        guard let value = rest.popFirst(), !value.isEmpty, !value.hasPrefix("-") else {
            throw Failure("\(option) needs a value.")
        }
        return value
    }

    private static func size(_ option: String, in rest: inout ArraySlice<String>) throws(Failure) -> CGSize {
        let value = try Self.value(of: option, in: &rest)
        let sides = value.split(separator: "x", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        // A window's size is a floating-point one. Past 2^53 that can't hold every whole number, so a side could turn
        // into another one, even one that no longer fits an Int.
        guard sides.count == 2, sides.allSatisfy({ $0 > 0 && Int(exactly: Double($0)) == $0 }) else {
            throw Failure("\(option) needs a size such as 680x460, not \"\(value)\".")
        }
        return CGSize(width: sides[0], height: sides[1])
    }
}
