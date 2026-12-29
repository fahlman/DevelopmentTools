import CoreGraphics
import Foundation
import LaunchChecking
import Testing
import ToolSupport

@Suite("check-launch's options")
struct OptionsTests {
    private let app = URL(filePath: "/Apps/Example.app")

    @Test("Each window rule is read with its size, in any order")
    func rules() throws {
        let window = Options(app: app, identifier: "an.app", rule: .required(minimum: CGSize(width: 680, height: 460)))
        #expect(try Options(["/Apps/Example.app", "--identifier", "an.app", "--window", "680x460"]) == window)
        var none = Options(app: app, identifier: "an.app", rule: .forbidden(minimum: CGSize(width: 360, height: 64)))
        #expect(try Options(["--no-window", "360x64", "--identifier", "an.app", "/Apps/Example.app"]) == none)
        none.withoutWindowList = true
        #expect(try Options(["/Apps/Example.app", "--without-window-list", "--identifier", "an.app", "--no-window",
                             "360x64"]) == none)
    }

    @Test("A command that isn't complete and clear is refused", arguments: [
        ("", "Which app?"),
        ("A.app --window 1x1", "--identifier is missing."),
        ("A.app --identifier a", "Give one window rule, --window or --no-window."),
        ("A.app --identifier a --window 1x1 --no-window 1x1", "\"--no-window\" isn't an option, or is one too many."),
        ("A.app B.app --identifier a --window 1x1", "\"B.app\" isn't an option, or is one too many."),
        ("A.app --identifier a --identifier b --window 1x1", "\"--identifier\" isn't an option, or is one too many."),
        ("A.app --windows 1x1 --identifier a", "\"--windows\" isn't an option, or is one too many."),
        ("A.app --window 1x1 --identifier", "--identifier needs a value."),
        ("A.app --identifier --window 1x1", "--identifier needs a value."),
        ("A.app --identifier a --window 680", "--window needs a size such as 680x460, not \"680\"."),
        ("A.app --identifier a --window 0x460", "--window needs a size such as 680x460, not \"0x460\"."),
        ("A.app --identifier a --window 1x2x3", "--window needs a size such as 680x460, not \"1x2x3\"."),
        ("A.app --identifier a --no-window wide", "--no-window needs a size such as 680x460, not \"wide\"."),
        // The largest Int, and the first whole number that a Double can't hold.
        ("A.app --identifier a --window 9223372036854775807x460",
         "--window needs a size such as 680x460, not \"9223372036854775807x460\"."),
        ("A.app --identifier a --no-window 360x9007199254740993",
         "--no-window needs a size such as 680x460, not \"360x9007199254740993\"."),
    ])
    func mistakes(command: String, message: String) {
        #expect(throws: Failure(message)) { try Options(command.split(separator: " ").map(String.init)) }
    }
}
