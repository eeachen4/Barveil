import BarveilCore
import BarveilUI
import SwiftUI

@main
struct BarveilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(viewModel: appDelegate.ensureSettingsViewModel())
        }
    }
}
