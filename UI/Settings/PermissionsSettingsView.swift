import BarveilCore
import SwiftUI

struct PermissionsSettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Privacy & Permissions")
                            .font(.title3.weight(.semibold))
                        Text("Core hiding and proxy icons operate without Screen Recording permission.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        viewModel.refreshPermissions()
                    } label: {
                        Label("Refresh Status", systemImage: "arrow.clockwise")
                    }
                }

                ForEach(PermissionKind.allCases) { kind in
                    permissionCard(for: kind)
                }
            }
            .padding()
        }
        .navigationTitle("Permissions")
        .onAppear {
            viewModel.refreshPermissions()
        }
    }

    private func permissionCard(for kind: PermissionKind) -> some View {
        let status = viewModel.permissionSnapshot.status(for: kind)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: symbolName(for: kind))
                    .font(.title3)
                    .foregroundStyle(status.isGranted ? .green : .orange)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(kind.displayName)
                            .font(.headline)

                        if kind.isOptionalEnhancement {
                            Text("Optional Enhancement / 可选增强")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(kind.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                statusBadge(status)
            }

            HStack {
                if kind == .fullDiskAccess && viewModel.engineKind == .legacy {
                    Text("Not required on \(viewModel.engineKind.description) (used on macOS 27+).")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if !status.isGranted && kind != .fullDiskAccess {
                    Button("Request Access") {
                        viewModel.requestPermission(for: kind)
                    }
                    .controlSize(.small)
                }
                Button("Open System Settings") {
                    viewModel.openSystemSettings(for: kind)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func statusBadge(_ status: PermissionStatus) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case .granted: return ("Granted", .green)
            case .denied: return ("Not Granted", .orange)
            case .unknown: return ("Unknown", .secondary)
            }
        }()
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }

    private func symbolName(for kind: PermissionKind) -> String {
        switch kind {
        case .accessibility: return "figure.wave.circle"
        case .fullDiskAccess: return "internaldrive"
        case .screenRecording: return "record.circle"
        }
    }
}
