import Foundation
import os

/// Captures the exact pre-modification state of a Control Center visibility key
/// so rollback restores both explicit booleans and originally absent keys accurately.
public enum OriginalVisibilityEntry: Codable, Equatable, Sendable {
    case present(Bool)
    case absent
}

/// Persisted snapshot written to `~/Library/Application Support/Barveil/backup.json` before mutating Control Center preferences.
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

/// Abstraction over macOS `cfprefsd` (`CFPreferences`) so Control Center reads/writes
/// stay synchronized with `cfprefsd` in production while remaining headlessly testable.
public protocol ControlCenterPreferencesBackend: Sendable {
    func allKeys() throws -> [String]
    func boolValue(forKey key: String) throws -> Bool?
    func setBoolValue(_ value: Bool?, forKey key: String) throws
    @discardableResult
    func synchronize() throws -> Bool
}

/// Production `CFPreferences` backend communicating with `cfprefsd` for `com.apple.controlcenter`.
public struct CFPreferencesControlCenterBackend: ControlCenterPreferencesBackend {
    public let domain: String

    public init(domain: String = ControlCenterConfigStore.defaultDomain) {
        self.domain = domain
    }

    public func allKeys() throws -> [String] {
        let cfDomain = domain as CFString
        guard let cfKeys = CFPreferencesCopyKeyList(
            cfDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String] else {
            return []
        }
        return cfKeys
    }

    public func boolValue(forKey key: String) throws -> Bool? {
        let cfDomain = domain as CFString
        let cfKey = key as CFString
        guard let rawValue = CFPreferencesCopyAppValue(cfKey, cfDomain) else {
            return nil
        }
        if CFGetTypeID(rawValue) == CFBooleanGetTypeID() {
            return CFBooleanGetValue((rawValue as! CFBoolean))
        }
        if let number = rawValue as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    public func setBoolValue(_ value: Bool?, forKey key: String) throws {
        let cfDomain = domain as CFString
        let cfKey = key as CFString
        let cfValue: CFPropertyList? = value.map { $0 ? kCFBooleanTrue : kCFBooleanFalse }
        CFPreferencesSetValue(
            cfKey,
            cfValue,
            cfDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    }

    @discardableResult
    public func synchronize() throws -> Bool {
        CFPreferencesSynchronize(
            domain as CFString,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    }
}

/// Thread-safe in-memory backend for deterministic unit tests and concurrency stress tests.
public final class InMemoryControlCenterPreferencesBackend: ControlCenterPreferencesBackend {
    private struct Storage: Sendable {
        var entries: [String: Bool]
        var otherEntries: [String: String]
        var synchronizeCount: Int
    }

    private let lock: OSAllocatedUnfairLock<Storage>

    public init(
        initialEntries: [String: Bool] = [:],
        otherEntries: [String: String] = [:]
    ) {
        self.lock = OSAllocatedUnfairLock(
            initialState: Storage(
                entries: initialEntries,
                otherEntries: otherEntries,
                synchronizeCount: 0
            )
        )
    }

    public var synchronizeCount: Int {
        lock.withLock { $0.synchronizeCount }
    }

    public func snapshotEntries() -> [String: Bool] {
        lock.withLock { $0.entries }
    }

    public func snapshotOtherEntries() -> [String: String] {
        lock.withLock { $0.otherEntries }
    }

    public func allKeys() throws -> [String] {
        lock.withLock { state in
            Array(state.entries.keys) + Array(state.otherEntries.keys)
        }
    }

    public func boolValue(forKey key: String) throws -> Bool? {
        lock.withLock { $0.entries[key] }
    }

    public func setBoolValue(_ value: Bool?, forKey key: String) throws {
        lock.withLock { state in
            if let value {
                state.entries[key] = value
            } else {
                state.entries.removeValue(forKey: key)
            }
        }
    }

    @discardableResult
    public func synchronize() throws -> Bool {
        lock.withLock { state in
            state.synchronizeCount += 1
            return true
        }
    }
}

/// Safely reads, backs up, modifies, and rolls back macOS 27+ Control Center / MenuBarAgent visibility settings
/// via `CFPreferences` (`cfprefsd`) with `OSAllocatedUnfairLock` thread-safety.
public final class ControlCenterConfigStore: Sendable {
    public static let defaultDomain = "com.apple.controlcenter"
    public static let statusItemVisiblePrefix = "NSStatusItem Visible "

    public static let defaultBackupURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Barveil", isDirectory: true)
            .appendingPathComponent("backup.json", isDirectory: false)
    }()

    private struct LockedState: Sendable {
        var inMemoryDryRunBackup: ControlCenterBackup?
    }

    public let domain: String
    public let backupURL: URL
    public let isDryRun: Bool

    private let backend: any ControlCenterPreferencesBackend
    private let fullDiskAccessProvider: @Sendable () -> PermissionStatus
    private let notifySystemChange: @Sendable () -> Void
    private let lock: OSAllocatedUnfairLock<LockedState>

    public init(
        domain: String = ControlCenterConfigStore.defaultDomain,
        backupURL: URL = ControlCenterConfigStore.defaultBackupURL,
        isDryRun: Bool = false,
        backend: (any ControlCenterPreferencesBackend)? = nil,
        fullDiskAccessProvider: @escaping @Sendable () -> PermissionStatus = { PermissionManager.shared.checkFullDiskAccess() },
        notifySystemChange: @escaping @Sendable () -> Void = {}
    ) {
        self.domain = domain
        self.backupURL = backupURL
        self.isDryRun = isDryRun
        self.backend = backend ?? CFPreferencesControlCenterBackend(domain: domain)
        self.fullDiskAccessProvider = fullDiskAccessProvider
        self.notifySystemChange = notifySystemChange
        self.lock = OSAllocatedUnfairLock(initialState: LockedState(inMemoryDryRunBackup: nil))
    }

    /// Maps a bundle identifier to its Control Center status item visibility key.
    public static func plistKey(for bundleIdentifier: String) -> String {
        "\(statusItemVisiblePrefix)\(bundleIdentifier)"
    }

    /// Reads current visibility switches via `CFPreferences`.
    /// Throws `.permissionRequired(.fullDiskAccess)` if Full Disk Access is missing.
    public func readConfiguredVisibility() throws -> [String: Bool] {
        try enforceFullDiskAccessIfNeeded()
        return try lock.withLock { _ in
            let keys = try backend.allKeys()
            var result: [String: Bool] = [:]
            for key in keys where key.hasPrefix(Self.statusItemVisiblePrefix) {
                if let boolVal = try backend.boolValue(forKey: key) {
                    let bundleID = String(key.dropFirst(Self.statusItemVisiblePrefix.count))
                    result[bundleID] = boolVal
                }
            }
            return result
        }
    }

    /// Returns the currently persisted (or Dry-Run in-memory) backup snapshot if one exists.
    public func loadBackup() throws -> ControlCenterBackup? {
        try lock.withLock { state in
            try loadBackupLocked(state: state)
        }
    }

    /// Updates menu bar visibility switches for the given bundle identifiers after backing up original values.
    @discardableResult
    public func setVisibility(_ visible: Bool, for bundleIdentifiers: [String]) throws -> ControlCenterMutationResult {
        try enforceFullDiskAccessIfNeeded()

        let uniqueIDs = Array(Set(bundleIdentifiers)).sorted()
        return try lock.withLock { state in
            guard !uniqueIDs.isEmpty else {
                return ControlCenterMutationResult(
                    isDryRun: isDryRun,
                    affectedKeys: [],
                    didWriteToDisk: false,
                    backupSnapshot: try loadBackupLocked(state: state)
                )
            }

            let keys = uniqueIDs.map { Self.plistKey(for: $0) }
            let backup = try backupOriginalEntriesLocked(for: keys, state: &state)

            if isDryRun {
                return ControlCenterMutationResult(
                    isDryRun: true,
                    affectedKeys: keys,
                    didWriteToDisk: false,
                    backupSnapshot: backup
                )
            }

            for key in keys {
                try backend.setBoolValue(visible, forKey: key)
            }
            let synced = try backend.synchronize()
            guard synced else {
                throw MenuBarEngineError.configurationWriteFailed("CFPreferencesSynchronize failed for \(domain)")
            }
            notifySystemChange()

            return ControlCenterMutationResult(
                isDryRun: false,
                affectedKeys: keys,
                didWriteToDisk: true,
                backupSnapshot: backup
            )
        }
    }

    /// Restores every modified key to its exact original state captured in `backup.json`.
    @discardableResult
    public func restoreFromBackup(excluding excludedBundleIDs: Set<String> = []) throws -> ControlCenterMutationResult {
        try enforceFullDiskAccessIfNeeded()

        return try lock.withLock { state in
            guard var backup = try loadBackupLocked(state: state), !backup.originalEntries.isEmpty else {
                return ControlCenterMutationResult(
                    isDryRun: isDryRun,
                    affectedKeys: [],
                    didWriteToDisk: false,
                    backupSnapshot: nil
                )
            }

            let excludedKeys = Set(excludedBundleIDs.map { Self.plistKey(for: $0) })
            var restoredKeys: [String] = []
            var pendingWrites: [(key: String, value: Bool?)] = []

            for (key, originalEntry) in backup.originalEntries.sorted(by: { $0.key < $1.key }) {
                if excludedKeys.contains(key) {
                    continue
                }
                switch originalEntry {
                case .present(let originalValue):
                    pendingWrites.append((key, originalValue))
                case .absent:
                    pendingWrites.append((key, nil))
                }
                restoredKeys.append(key)
                backup.originalEntries.removeValue(forKey: key)
            }

            if isDryRun {
                state.inMemoryDryRunBackup = backup.originalEntries.isEmpty ? nil : backup
                return ControlCenterMutationResult(
                    isDryRun: true,
                    affectedKeys: restoredKeys,
                    didWriteToDisk: false,
                    backupSnapshot: state.inMemoryDryRunBackup
                )
            }

            if !pendingWrites.isEmpty {
                for entry in pendingWrites {
                    try backend.setBoolValue(entry.value, forKey: entry.key)
                }
                let synced = try backend.synchronize()
                guard synced else {
                    throw MenuBarEngineError.restoreFailed("CFPreferencesSynchronize failed while restoring \(domain)")
                }
                notifySystemChange()
            }

            let fileManager = FileManager.default
            if backup.originalEntries.isEmpty {
                if fileManager.fileExists(atPath: backupURL.path) {
                    try? fileManager.removeItem(at: backupURL)
                }
            } else {
                try persistBackupLocked(backup)
            }

            return ControlCenterMutationResult(
                isDryRun: false,
                affectedKeys: restoredKeys,
                didWriteToDisk: !restoredKeys.isEmpty,
                backupSnapshot: backup.originalEntries.isEmpty ? nil : backup
            )
        }
    }

    // MARK: - Internal Locked Helpers

    private func enforceFullDiskAccessIfNeeded() throws {
        let status = fullDiskAccessProvider()
        guard status == .granted else {
            throw MenuBarEngineError.permissionRequired(.fullDiskAccess)
        }
    }

    private func loadBackupLocked(state: LockedState) throws -> ControlCenterBackup? {
        if isDryRun, let inMemory = state.inMemoryDryRunBackup {
            return inMemory
        }
        let fileManager = FileManager.default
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

    private func backupOriginalEntriesLocked(
        for keys: [String],
        state: inout LockedState
    ) throws -> ControlCenterBackup {
        var backup = (try? loadBackupLocked(state: state)) ?? ControlCenterBackup()
        var didAddEntries = false

        for key in keys where backup.originalEntries[key] == nil {
            if let existing = try backend.boolValue(forKey: key) {
                backup.originalEntries[key] = .present(existing)
            } else {
                backup.originalEntries[key] = .absent
            }
            didAddEntries = true
        }

        if isDryRun {
            state.inMemoryDryRunBackup = backup
            return backup
        }

        let fileManager = FileManager.default
        if didAddEntries || !fileManager.fileExists(atPath: backupURL.path) {
            try persistBackupLocked(backup)
        }
        return backup
    }

    private func persistBackupLocked(_ backup: ControlCenterBackup) throws {
        do {
            let fileManager = FileManager.default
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
}
