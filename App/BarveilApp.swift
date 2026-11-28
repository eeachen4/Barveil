import AppKit

/// Pure AppKit entry point so `AppDelegate` is the single owner of `settingsWindow`
/// creation, reuse, and activation without a conflicting SwiftUI `Settings` scene.
@main
@MainActor
enum BarveilApp {
    private static let appDelegate = AppDelegate()

    static func main() {
        let application = NSApplication.shared
        application.delegate = appDelegate
        application.run()
    }
}
