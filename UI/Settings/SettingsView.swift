import BarveilCore
import SwiftUI

/// Initial settings container for Milestone 1. Replaced with full `NavigationSplitView` UI in Milestone 6.
public struct SettingsView: View {
    public let engineKind: EngineKind
    public let osVersionDescription: String

    public init(
        engineKind: EngineKind = EngineRouter.engineKind(),
        osVersionDescription: String = ProcessInfo.processInfo.operatingSystemVersionString
    ) {
        self.engineKind = engineKind
        self.osVersionDescription = osVersionDescription
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "menubar.rectangle")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("Barveil")
                .font(.title2.weight(.semibold))
            Text("Engine: \(engineKind.description)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("macOS \(osVersionDescription)")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(minWidth: 480, minHeight: 320)
        .padding()
    }
}
