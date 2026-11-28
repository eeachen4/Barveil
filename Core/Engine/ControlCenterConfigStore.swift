import Foundation

/// Captures the exact pre-modification state of a Control Center visibility key
/// so rollback restores both explicit booleans and originally absent keys accurately.
public enum OriginalVisibilityEntry: Codable, Equatable, Sendable {
    case present(Bool)
    case absent
}

/// Persisted snapshot written to `~/Library/Application Support/Barveil/backup.json` before mutating Control Center plist.
public struct ControlCenterBackup: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let createdAt: Date
    public var originalEntries: [String: OriginalVisibilityEntry]

    public init(
        schemaVersion: Int = 1,
        createdAt: Date = Date(),
        originalEntries: [String: OriginalVisibilityEntry] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.originalEntries = originalEntries
    }
}

/// Summary returned after a mutation or rollback (including Dry-Run simulations).
public struct ControlCenterMutationResult: Equatable, Sendable {
    public let isDryRun: Bool
    public let affectedKeys: [String]
    public let didWriteToDisk: Bool
    public let backupSnapshot: ControlCenterBackup?

    public init(
        isDryRun: Bool,
        affectedKeys: [String],
        didWriteToDisk: Bool,
        backupSnapshot: ControlCenterBackup?
    ) {
        self.isDryRun = isDryRun
        self.affectedKeys = affectedKeys
        self.didWriteToDisk = didWriteToDisk
        self.backupSnapshot = backupSnapshot
    }
}

/// Safely reads, backs up, modifies, and rolls back macOS 27+ Control Center / MenuBarAgent visibility settings.
public final class ControlCenterConfigStore: @unchecked Sendable {
    public static let statusItemVisiblePrefix = "NSStatusItem Visible "

    public static let defaultPlistURL: URL = {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Preferences/com.apple.controlcenter.plist", isDirectory: false)
    }()

    public static let defaultBackupURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Barveil", isDirectory: true)
            .appendingPathComponent("backup.json", isDirectory: false)
    }()

    public let plistURL: URL
    public let backupURL: URL
    public let isDryRun: Bool

    private let fileManager: FileManager
    private let fullDiskAccessProvider: () -> PermissionStatus
    private let notifySystemChange: () -> Void
    private var inMemoryDryRunBackup: ControlCenterBackup?

    public init(
        plistURL: URL = ControlCenterConfigStore.defaultPlistURL,
        backupURL: URL = ControlCenterConfigStore.defaultBackupURL,
        isDryRun: Bool = false,
        fileManager: FileManager = .default,
        fullDiskAccessProvider: @escaping () -> PermissionStatus = { PermissionManager.shared.checkFullDiskAccess() },
        notifySystemChange: @escaping () -> Void = {
            CFPreferencesAppSynchronize("com.apple.controlcenter" as CFString)
        }
    ) {
        self.plistURL = plistURL
        self.backupURL = backupURL
        self.isDryRun = isDryRun
        self.fileManager = fileManager
        self.fullDiskAccessProvider = fullDiskAccessProvider
        self.notifySystemChange = notifySystemChange
    }

    /// Maps a bundle identifier to its Control Center status item visibility key.
    public static func plistKey(for bundleIdentifier: String) -> String {
        "\(statusItemVisiblePrefix)\(bundleIdentifier)"
    }

    /// Reads current visibility switches from the Control Center plist.
    /// Throws `.permissionRequired(.fullDiskAccess)` if Full Disk Access is missing.
    public func readConfiguredVisibility() throws -> [String: Bool] {
        try enforceFullDiskAccessIfNeeded()
        let plist = try readPlistDictionary()
        var result: [String: Bool] = [:]
        for (key, value) in plist where key.hasPrefix(Self.statusItemVisiblePrefix) {
            let bundleID = String(key.dropFirst(Self.statusItemVisiblePrefix.count))
            if let boolVal = value as? Bool {
                result[bundleID] = boolVal
            } else if let numberVal = value as? NSNumber {
                result[bundleID] = numberVal.boolValue
            }
        }
        return result
    }

    /// Returns the currently persisted (or Dry-Run in-memory) backup snapshot if one exists.
    public func loadBackup() throws -> ControlCenterBackup? {
        if isDryRun, let inMemoryDryRunBackup {
            return inMemoryDryRunBackup
        }
        guard fileManager.fileExists(atPath: backupURL.path) else {
            return nil
        }
        do {
            let data = try Data(contentsOf: backupURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ControlCenterBackup.self, from: data)
        } catch {
            throw MenuBarEngineError.backupFailed(error.localizedDescription)
        }
    }

    /// Updates menu bar visibility switches for the given bundle identifiers after backing up original values.
    @discardableResult
    public func setVisibility(_ visible: Bool, for bundleIdentifiers: [String]) throws -> ControlCenterMutationResult {
        try enforceFullDiskAccessIfNeeded()

        let uniqueIDs = Array(Set(bundleIdentifiers)).sorted()
        guard !uniqueIDs.isEmpty else {
            return ControlCenterMutationResult(
                isDryRun: isDryRun,
                affectedKeys: [],
                didWriteToDisk: false,
                backupSnapshot: try loadBackup()
            )
        }

        var plist = try readPlistDictionary()
        let keys = uniqueIDs.map { Self.plistKey(for: $0) }
        let backup = try backupOriginalEntries(for: keys, currentPlist: plist)

        for key in keys {
            plist[key] = visible
        }

        if isDryRun {
            return ControlCenterMutationResult(
                isDryRun: true,
                affectedKeys: keys,
                didWriteToDisk: false,
                backupSnapshot: backup
            )
        }

        try writePlistDictionary(plist)
        notifySystemChange()

        return ControlCenterMutationResult(
            isDryRun: false,
            affectedKeys: keys,
            didWriteToDisk: true,
            backupSnapshot: backup
        )
    }

    /// Restores every modified key to its exact original state captured in `backup.json`.
    @discardableResult
    public func restoreFromBackup(excluding excludedBundleIDs: Set<String> = []) throws -> ControlCenterMutationResult {
        try enforceFullDiskAccessIfNeeded()

        guard var backup = try loadBackup(), !backup.originalEntries.isEmpty else {
            return ControlCenterMutationResult(
                isDryRun: isDryRun,
                affectedKeys: [],
                didWriteToDisk: false,
                backupSnapshot: nil
            )
        }

        var plist = try readPlistDictionary()
        let excludedKeys = Set(excludedBundleIDs.map { Self.plistKey(for: $0) })
        var restoredKeys: [String] = []

        for (key, originalEntry) in backup.originalEntries.sorted(by: { $0.key < $1.key }) {
            if excludedKeys.contains(key) {
                continue
            }
            switch originalEntry {
            case .present(let originalValue):
                plist[key] = originalValue
            case .absent:
                plist.removeValue(forKey: key)
            }
            restoredKeys.append(key)
            backup.originalEntries.removeValue(forKey: key)
        }

        if isDryRun {
            inMemoryDryRunBackup = backup.originalEntries.isEmpty ? nil : backup
            return ControlCenterMutationResult(
                isDryRun: true,
                affectedKeys: restoredKeys,
                didWriteToDisk: false,
                backupSnapshot: inMemoryDryRunBackup
            )
        }

        if !restoredKeys.isEmpty {
            try writePlistDictionary(plist)
            notifySystemChange()
        }

        if backup.originalEntries.isEmpty {
            if fileManager.fileExists(atPath: backupURL.path) {
                try? fileManager.removeItem(at: backupURL)
            }
        } else {
            try persistBackup(backup)
        }

        return ControlCenterMutationResult(
            isDryRun: false,
            affectedKeys: restoredKeys,
            didWriteToDisk: !restoredKeys.isEmpty,
            backupSnapshot: backup.originalEntries.isEmpty ? nil : backup
        )
    }

    // MARK: - Internal Helpers

    private func enforceFullDiskAccessIfNeeded() throws {
        let status = fullDiskAccessProvider()
        guard status == .granted else {
            throw MenuBarEngineError.permissionRequired(.fullDiskAccess)
        }
    }

    private func backupOriginalEntries(
        for keys: [String],
        currentPlist: [String: Any]
    ) throws -> ControlCenterBackup {
        var backup = (try? loadBackup()) ?? ControlCenterBackup()
        var didAddEntries = false

        for key in keys where backup.originalEntries[key] == nil {
            if let existing = currentPlist[key] as? Bool {
                backup.originalEntries[key] = .present(existing)
            } else if let existingNum = currentPlist[key] as? NSNumber {
                backup.originalEntries[key] = .present(existingNum.boolValue)
            } else {
                backup.originalEntries[key] = .absent
            }
            didAddEntries = true
        }

        if isDryRun {
            inMemoryDryRunBackup = backup
            return backup
        }

        if didAddEntries || !fileManager.fileExists(atPath: backupURL.path) {
            try persistBackup(backup)
        }
        return backup
    }

    private func persistBackup(_ backup: ControlCenterBackup) throws {
        do {
            let directory = backupURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(backup)
            try data.write(to: backupURL, options: .atomic)
        } catch {
            throw MenuBarEngineError.backupFailed(error.localizedDescription)
        }
    }

    private func readPlistDictionary() throws -> [String: Any] {
        guard fileManager.fileExists(atPath: plistURL.path) else {
            return [:]
        }
        do {
            let data = try Data(contentsOf: plistURL)
            guard !data.isEmpty else { return [:] }
            let plistObject = try PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            )
            return plistObject as? [String: Any] ?? [:]
        } catch let error as NSError {
            if isPermissionError(error) {
                throw MenuBarEngineError.permissionRequired(.fullDiskAccess)
            }
            throw MenuBarEngineError.configurationWriteFailed("Failed to read Control Center plist: \(error.localizedDescription)")
        }
    }

    private func writePlistDictionary(_ dict: [String: Any]) throws {
        do {
            let directory = plistURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let data = try PropertyListSerialization.data(
                fromPropertyList: dict,
                format: .binary,
                options: 0
            )
            try data.write(to: plistURL, options: .atomic)
        } catch let error as NSError {
            if isPermissionError(error) {
                throw MenuBarEngineError.permissionRequired(.fullDiskAccess)
            }
            throw MenuBarEngineError.configurationWriteFailed(error.localizedDescription)
        }
    }

    private func isPermissionError(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain {
            return error.code == NSFileReadNoPermissionError || error.code == NSFileWriteNoPermissionError
        }
        if error.domain == NSPOSIXErrorDomain {
            return error.code == Int(EPERM) || error.code == Int(EACCES)
        }
        return false
    }
}
