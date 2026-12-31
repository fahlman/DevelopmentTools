// The program inside the small apps that check-launch-control makes. The app's Info.plist says how big its windows are
// and when it shows them: "launch", "reopen" for when it is opened again while it runs, or nothing for never. They go
// behind the others and the app has no Dock icon, so the control doesn't get in the way of whoever is using the Mac.
import AppKit

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    private let moment = Bundle.main.object(forInfoDictionaryKey: "LaunchFixtureMoment") as? String
    /// The width and height of each window, with its title bar.
    private let sizes = Bundle.main.object(forInfoDictionaryKey: "LaunchFixtureSizes") as? [[Int]] ?? []
    private var windows: [NSWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if moment == "launch" { showWindows() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if moment == "reopen" { showWindows() }
        return false
    }

    private func showWindows() {
        guard windows.isEmpty else { return }
        windows = sizes.map { size in
            let frame = NSRect(x: 50, y: 50, width: size[0], height: size[1])
            let content = NSWindow.contentRect(forFrameRect: frame, styleMask: [.titled])
            let window = NSWindow(contentRect: content, styleMask: [.titled], backing: .buffered, defer: false)
            // While a window opens with an animation, macOS lists it at other sizes. Here a single point decides.
            window.animationBehavior = .none
            window.orderBack(nil)
            return window
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Delegate()
app.delegate = delegate
app.run()
