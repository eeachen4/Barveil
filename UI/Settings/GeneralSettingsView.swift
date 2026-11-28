import BarveilCore
import Carbon
import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel

    private static let hotkeyPresets: [(label: String, descriptor: HotkeyDescriptor)] = [
        ("⌃⌥H (Default)", .defaultToggle),
        ("⌃⌥B", HotkeyDescriptor(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | optionKey))),
        ("⌘⇧H", HotkeyDescriptor(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(cmdKey | shiftKey))),
        ("⌥Space", HotkeyDescriptor(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)))
    ]

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch Barveil at Login", isOn: Binding(
                    get: { viewModel.launchAtLoginEnabled },
                    set: { viewModel.setLaunchAtLogin($0) }
                ))
                Text("SMAppService status: \(viewModel.launchAtLoginStatus)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Expand Mode") {
                Picker("Reveal Hidden Icons", selection: Binding(
                    get: { viewModel.supportsFloatingBar ? viewModel.preferences.expandMode : .inline },
                    set: { viewModel.preferencesStore.preferences.expandMode = $0 }
                )) {
                    ForEach(ExpandMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!viewModel.supportsFloatingBar)

                if !viewModel.supportsFloatingBar {
                    Label(
                        "Floating Bar is unavailable on \(viewModel.engineKind.description) due to MenuBarAgent single-window architecture.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if viewModel.preferences.expandMode == .floatingBar {
                    Text("Shows a frosted Ice Bar-style floating panel 6pt below the Barveil button.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Expands hidden menu bar icons directly inline inside the macOS menu bar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Trigger & Auto-Collapse") {
                Picker("Global Hotkey", selection: Binding(
                    get: { viewModel.preferences.hotkey },
                    set: { viewModel.preferencesStore.preferences.hotkey = $0 }
                )) {
                    ForEach(Self.hotkeyPresets, id: \.descriptor) { preset in
                        Text(preset.label).tag(preset.descriptor)
                    }
                }

                Toggle("Auto-collapse when cursor leaves menu bar", isOn: Binding(
                    get: { viewModel.preferences.autoCollapseEnabled },
                    set: { viewModel.preferencesStore.preferences.autoCollapseEnabled = $0 }
                ))
                .disabled(viewModel.engineKind == .modern)

                if viewModel.preferences.autoCollapseEnabled && viewModel.engineKind == .legacy {
                    HStack {
                        Text("Auto-collapse delay")
                        Spacer()
                        Slider(
                            value: Binding(
                                get: { viewModel.preferences.autoCollapseDelay },
                                set: { viewModel.preferencesStore.preferences.autoCollapseDelay = $0 }
                            ),
                            in: 1.0...15.0,
                            step: 0.5
                        )
                        .frame(width: 160)
                        Text(String(format: "%.1fs", viewModel.preferences.autoCollapseDelay))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }

            Section("Multi-Display Adaptation") {
                Toggle("Automatically expand on external non-notch displays", isOn: Binding(
                    get: { viewModel.preferences.autoExpandOnExternalDisplay },
                    set: { viewModel.preferencesStore.preferences.autoExpandOnExternalDisplay = $0 }
                ))
                .disabled(viewModel.engineKind == .modern)

                Text("Detects screen notch presence via NSScreen.auxiliaryTopLeftArea and expands hidden icons when ample menu bar width is available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Live Controls") {
                HStack {
                    Button(viewModel.isHidden ? "Expand Menu Bar Items" : "Collapse Menu Bar Items") {
                        viewModel.toggleHidden()
                    }
                    Spacer()
                    Text("Shortcut: \(viewModel.preferences.hotkey.displayString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage = viewModel.errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}
