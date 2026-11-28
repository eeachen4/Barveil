import Combine
import Foundation

/// Unified persisted user preferences shared across Legacy and Modern engines.
public struct BarveilPreferences: Codable, Equatable, Sendable {
    public var launchAtLogin: Bool
    public var expandMode: ExpandMode
    public var autoCollapseEnabled: Bool
    public var autoCollapseDelay: TimeInterval
    public var autoExpandOnExternalDisplay: Bool
    public var hotkey: HotkeyDescriptor
    public var itemSections: [String: MenuBarSection]

    public init(
        launchAtLogin: Bool = false,
        expandMode: ExpandMode = .inline,
        autoCollapseEnabled: Bool = true,
        autoCollapseDelay: TimeInterval = 5.0,
        autoExpandOnExternalDisplay: Bool = true,
        hotkey: HotkeyDescriptor = .defaultToggle,
        itemSections: [String: MenuBarSection] = [:]
    ) {
        self.launchAtLogin = launchAtLogin
        self.expandMode = expandMode
        self.autoCollapseEnabled = autoCollapseEnabled
        self.autoCollapseDelay = autoCollapseDelay
        self.autoExpandOnExternalDisplay = autoExpandOnExternalDisplay
        self.hotkey = hotkey
        self.itemSections = itemSections
    }
}

/// Atomic JSON-backed preference store located in `~/Library/Application Support/Barveil/preferences.json`.
@MainActor
public final class PreferencesStore: ObservableObject {
    public nonisolated static let defaultFileURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Barveil", isDirectory: true)
            .appendingPathComponent("preferences.json", isDirectory: false)
    }()

    @Published public var preferences: BarveilPreferences {
        didSet {
            if preferences != oldValue {
                save()
            }
        }
    }

    public let fileURL: URL
    private let fileManager: FileManager

    public init(
        fileURL: URL = PreferencesStore.defaultFileURL,
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.preferences = Self.load(from: fileURL, fileManager: fileManager) ?? BarveilPreferences()
    }

    public func section(for bundleIdentifier: String) -> MenuBarSection {
        preferences.itemSections[bundleIdentifier] ?? .visible
    }

    public func setSection(_ section: MenuBarSection, for bundleIdentifier: String) {
        if section == .visible {
            preferences.itemSections.removeValue(forKey: bundleIdentifier)
        } else {
            preferences.itemSections[bundleIdentifier] = section
        }
    }

    @discardableResult
    public func save() -> Bool {
        do {
            let directory = fileURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(preferences)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            print("[Barveil] Failed to persist preferences to \(fileURL.path): \(error.localizedDescription)")
            return false
        }
    }

    public func reload() {
        if let loaded = Self.load(from: fileURL, fileManager: fileManager) {
            self.preferences = loaded
        }
    }

    private static func load(from url: URL, fileManager: FileManager) -> BarveilPreferences? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(BarveilPreferences.self, from: data)
        } catch {
            print("[Barveil] Failed to load preferences from \(url.path): \(error.localizedDescription)")
            return nil
        }
    }
}
