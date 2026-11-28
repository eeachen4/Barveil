import BarveilCore
import SwiftUI

struct MenuBarItemsSettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var searchText: String = ""

    private var filteredItems: [MenuBarItem] {
        guard !searchText.isEmpty else { return viewModel.items }
        return viewModel.items.filter {
            $0.appName.localizedCaseInsensitiveContains(searchText)
                || $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Engine Status Banner
            HStack(spacing: 12) {
                Image(systemName: viewModel.engineKind == .legacy ? "menubar.dock.rectangle" : "macwindow.on.rectangle")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Active Engine:")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(viewModel.engineKind.description)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    Text(
                        viewModel.engineKind == .legacy
                            ? "Hold ⌘ and drag icons to the left of Barveil's divider in the menu bar, or organize app groups below."
                            : "Managing menu bar items via Control Center safe backup & rollback store."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    Task { await viewModel.refreshItems() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoadingItems)
            }
            .padding()
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            if let missingKind = viewModel.missingPermissionKind {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(.orange)
                    Text("\(missingKind.displayName) is required to apply menu bar changes on \(viewModel.engineKind.description).")
                        .font(.caption)
                    Spacer()
                    Button("Open System Settings") {
                        viewModel.openSystemSettings(for: missingKind)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(Color.orange.opacity(0.12))

                Divider()
            }

            HStack {
                TextField("Filter applications…", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                Spacer()

                Text("\(filteredItems.count) items")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)

            if viewModel.isLoadingItems && viewModel.items.isEmpty {
                Spacer()
                ProgressView("Scanning menu bar applications…")
                Spacer()
            } else if filteredItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "menubar.rectangle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No matching menu bar applications")
                        .font(.headline)
                    Text("Launch third-party menu bar apps and click Refresh.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                List(filteredItems) { item in
                    HStack(spacing: 12) {
                        Image(nsImage: viewModel.icon(for: item))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 24, height: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.appName)
                                .font(.body.weight(.medium))
                            Text(item.bundleIdentifier)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Picker(
                            "Section",
                            selection: Binding(
                                get: { item.section },
                                set: { viewModel.updateSection($0, for: item) }
                            )
                        ) {
                            ForEach(MenuBarSection.allCases, id: \.self) { section in
                                Text(section.displayName).tag(section)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .navigationTitle("Menu Bar Items")
        .task {
            await viewModel.refreshItems()
        }
    }
}
