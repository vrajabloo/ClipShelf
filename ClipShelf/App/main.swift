import AppKit

// A menu-bar agent has no storyboard or SwiftUI scene, so the application is
// started by hand. `run()` returns only when the app quits, which keeps the
// delegate alive for the life of the process.
MainActor.assumeIsolated {
    let application = NSApplication.shared
    let appDelegate = AppDelegate()
    application.delegate = appDelegate
    application.setActivationPolicy(.accessory)
    application.run()
}
