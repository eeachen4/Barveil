import AppKit
import BarveilCore
import SwiftUI

/// Native macOS `NavigationSplitView` settings window for Barveil.
public struct SettingsView: View {
    @ObservedObject public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: Binding(
                get: { Optional(viewModel.selectedTab) },
                set: { if let tab = $0 { viewModel.selectedTab = tab } }
            )) { tab in
                Label(tab.title, systemImage: tab.symbolName)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 220)
        } detail: {
            Group {
                switch viewModel.selectedTab {
                case .general:
                    GeneralSettingsView(viewModel: viewModel)
                case .menuBarItems:
                    MenuBarItemsSettingsView(viewModel: viewModel)
                case .customIcons:
                    CustomIconsSettingsView(viewModel: viewModel)
                case .permissions:
                    PermissionsSettingsView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 460)
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in
            viewModel.refreshPermissions()
            viewModel.refreshLaunchAtLoginStatus()
        }
        .onAppear {
            viewModel.refreshAll()
        }
    }
}
