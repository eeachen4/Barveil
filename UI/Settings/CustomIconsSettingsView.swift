import AppKit
import BarveilCore
import SwiftUI
import UniformTypeIdentifiers

struct CustomIconsSettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var editingConfig: ProxyIconConfig?
    @State private var isShowingNewSheet: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Proxy Menu Bar Icons")
                        .font(.headline)
                    Text("Replace third-party menu bar icons with custom SF Symbols or 18×18 pt PNG/SVG assets.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    isShowingNewSheet = true
                } label: {
                    Label("Add Proxy Icon", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            .background(Color(nsColor: .controlBackgroundColor))

            if viewModel.engineKind == .legacy {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("Tip: Hold ⌘ and drag the target app's original icon to the left of Barveil's divider to avoid seeing both icons.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.03))
            }

            Divider()

            let configs = viewModel.preferences.proxyIcons
            if configs.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("No Custom Icons Configured")
                        .font(.headline)
                    Text("Add a proxy icon rule to customize any running app's menu bar icon without modifying its app bundle.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                    Button("Add First Proxy Icon") {
                        isShowingNewSheet = true
                    }
                    .padding(.top, 4)
                }
                Spacer()
            } else {
                List {
                    ForEach(configs) { config in
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(width: 30, height: 30)
                                if let image = ProxyIconManager.renderIcon(for: config) {
                                    Image(nsImage: image)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 18, height: 18)
                                } else {
                                    Image(systemName: "questionmark.square")
                                        .frame(width: 18, height: 18)
                                }
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(config.targetAppName ?? config.targetBundleID)
                                        .font(.body.weight(.medium))
                                    if viewModel.proxyIconManager.mountedConfigIDs.contains(config.id) {
                                        Text("Active")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.green.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text("\(config.customIconType.displayLabel) • \(config.clickAction.displayName)\(config.isTemplate ? " • Monochrome" : "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Toggle("", isOn: Binding(
                                get: { config.isEnabled },
                                set: { enabled in
                                    var updated = config
                                    updated.isEnabled = enabled
                                    viewModel.upsertProxyIcon(updated)
                                }
                            ))
                            .labelsHidden()

                            Button("Edit") {
                                editingConfig = config
                            }
                            .controlSize(.small)

                            Button(role: .destructive) {
                                viewModel.removeProxyIcon(id: config.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Restore Original Icon")
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Custom Icons")
        .sheet(isPresented: $isShowingNewSheet) {
            ProxyIconEditorSheet(
                existingConfig: nil,
                candidates: viewModel.availableApplicationsForPicker(),
                onSave: { newConfig in
                    viewModel.upsertProxyIcon(newConfig)
                    isShowingNewSheet = false
                },
                onCancel: {
                    isShowingNewSheet = false
                }
            )
        }
        .sheet(item: $editingConfig) { config in
            ProxyIconEditorSheet(
                existingConfig: config,
                candidates: viewModel.availableApplicationsForPicker(),
                onSave: { updated in
                    viewModel.upsertProxyIcon(updated)
                    editingConfig = nil
                },
                onCancel: {
                    editingConfig = nil
                }
            )
        }
    }
}

private struct ProxyIconEditorSheet: View {
    enum IconSourceMode: String, CaseIterable {
        case sfSymbol = "SF Symbol"
        case customImage = "Local PNG / SVG"
    }

    enum ClickActionMode: String, CaseIterable {
        case forwardToOriginal = "Forward to Original Icon"
        case activateApp = "Activate Application"
        case openURL = "Open Deep Link / URL"
    }

    private static let curatedSymbols = [
        "bolt.fill", "star.fill", "sparkles", "bubble.left.fill", "paperplane.fill",
        "terminal.fill", "music.note", "headphones", "cloud.fill", "lock.fill",
        "bell.fill", "flame.fill", "leaf.fill", "cpu", "wifi", "gearshape.fill"
    ]

    let existingConfig: ProxyIconConfig?
    let candidates: [AppPickerCandidate]
    let onSave: (ProxyIconConfig) -> Void
    let onCancel: () -> Void

    @State private var targetBundleID: String
    @State private var targetAppName: String
    @State private var iconSourceMode: IconSourceMode
    @State private var symbolName: String
    @State private var customImagePath: String
    @State private var isTemplate: Bool
    @State private var clickActionMode: ClickActionMode
    @State private var deepLinkURL: String
    @State private var importError: String?

    init(
        existingConfig: ProxyIconConfig?,
        candidates: [AppPickerCandidate],
        onSave: @escaping (ProxyIconConfig) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existingConfig = existingConfig
        self.candidates = candidates
        self.onSave = onSave
        self.onCancel = onCancel

        _targetBundleID = State(initialValue: existingConfig?.targetBundleID ?? candidates.first?.bundleIdentifier ?? "")
        _targetAppName = State(initialValue: existingConfig?.targetAppName ?? candidates.first?.appName ?? "")
        _isTemplate = State(initialValue: existingConfig?.isTemplate ?? true)

        switch existingConfig?.customIconType {
        case .customImage(let path):
            _iconSourceMode = State(initialValue: .customImage)
            _symbolName = State(initialValue: "sparkles")
            _customImagePath = State(initialValue: path)
        case .sfSymbol(let name):
            _iconSourceMode = State(initialValue: .sfSymbol)
            _symbolName = State(initialValue: name)
            _customImagePath = State(initialValue: "")
        case nil:
            _iconSourceMode = State(initialValue: .sfSymbol)
            _symbolName = State(initialValue: "sparkles")
            _customImagePath = State(initialValue: "")
        }

        switch existingConfig?.clickAction {
        case .activateApp:
            _clickActionMode = State(initialValue: .activateApp)
            _deepLinkURL = State(initialValue: "")
        case .openURL(let url):
            _clickActionMode = State(initialValue: .openURL)
            _deepLinkURL = State(initialValue: url)
        case .forwardToOriginal, nil:
            _clickActionMode = State(initialValue: .forwardToOriginal)
            _deepLinkURL = State(initialValue: "")
        }
    }

    private var previewConfig: ProxyIconConfig {
        let iconType: ProxyCustomIconType = iconSourceMode == .sfSymbol
            ? .sfSymbol(symbolName.isEmpty ? "sparkles" : symbolName)
            : .customImage(customImagePath)
        let action: ProxyClickAction
        switch clickActionMode {
        case .forwardToOriginal: action = .forwardToOriginal
        case .activateApp: action = .activateApp
        case .openURL: action = .openURL(deepLinkURL)
        }
        return ProxyIconConfig(
            id: existingConfig?.id ?? UUID(),
            targetBundleID: targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines),
            targetAppName: targetAppName.isEmpty ? nil : targetAppName,
            customIconType: iconType,
            isTemplate: isTemplate,
            clickAction: action,
            isEnabled: existingConfig?.isEnabled ?? true
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Target Application") {
                    if !candidates.isEmpty {
                        Picker("Running App", selection: $targetBundleID) {
                            ForEach(candidates) { candidate in
                                Text("\(candidate.appName) (\(candidate.bundleIdentifier))")
                                    .tag(candidate.bundleIdentifier)
                            }
                        }
                        .onChange(of: targetBundleID) { _, newValue in
                            if let match = candidates.first(where: { $0.bundleIdentifier == newValue }) {
                                targetAppName = match.appName
                            }
                        }
                    }

                    TextField("Bundle Identifier (e.g. com.tinyspeck.slackmacgap)", text: $targetBundleID)
                    TextField("Display Name (optional)", text: $targetAppName)
                }

                Section("Custom Icon") {
                    Picker("Icon Source", selection: $iconSourceMode) {
                        ForEach(IconSourceMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if iconSourceMode == .sfSymbol {
                        TextField("SF Symbol Name", text: $symbolName)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 8), count: 8), spacing: 8) {
                            ForEach(Self.curatedSymbols, id: \.self) { name in
                                Button {
                                    symbolName = name
                                } label: {
                                    Image(systemName: name)
                                        .frame(width: 28, height: 28)
                                        .background(
                                            symbolName == name ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 6)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        HStack {
                            Text(customImagePath.isEmpty ? "No image selected" : URL(fileURLWithPath: customImagePath).lastPathComponent)
                                .foregroundStyle(customImagePath.isEmpty ? .secondary : .primary)
                                .lineLimit(1)
                            Spacer()
                            Button("Import PNG / SVG…") {
                                pickLocalIconFile()
                            }
                        }
                        if let importError {
                            Text(importError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    Toggle("Monochrome Template Mode (auto-adapts to light/dark menu bar)", isOn: $isTemplate)

                    HStack {
                        Text("18×18 pt Preview")
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(spacing: 12) {
                            previewBadge(background: .white, label: "Light")
                            previewBadge(background: .black, label: "Dark")
                        }
                    }
                }

                Section("Left-Click Behavior") {
                    Picker("Action", selection: $clickActionMode) {
                        ForEach(ClickActionMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    if clickActionMode == .openURL {
                        TextField("URL or Deep Link (e.g. raycast://extensions)", text: $deepLinkURL)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(previewConfig)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || (iconSourceMode == .customImage && customImagePath.isEmpty)
                )
            }
            .padding()
        }
        .frame(width: 500, height: 540)
    }

    private func previewBadge(background: Color, label: String) -> some View {
        HStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(background)
                    .frame(width: 28, height: 24)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))
                if let img = ProxyIconManager.renderIcon(for: previewConfig) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                }
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func pickLocalIconFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .svg, .pdf]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let imported = try ProxyIconManager.importCustomIconFile(from: url)
                customImagePath = imported.path
                importError = nil
            } catch {
                importError = error.localizedDescription
            }
        }
    }
}
