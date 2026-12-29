// The program inside the small apps that check-launch-control makes. The app's Info.plist says when it shows its
// window: "launch", "reopen" for when it is opened again while it runs, or nothing for never. The window goes behind
// the others and the app has no Dock icon, so the control doesn't get in the way of whoever is using the Mac.
import AppKit

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    private let moment = Bundle.main.object(forInfoDictionaryKey: "LaunchFixtureWindow") as? String
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if moment == "launch" { showWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if moment == "reopen" { showWindow() }
        return false
    }

    private func showWindow() {
        guard window == nil else { return }
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 400, height: 80), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.orderBack(nil)
        self.window = window
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Delegate()
app.delegate = delegate
app.run()
