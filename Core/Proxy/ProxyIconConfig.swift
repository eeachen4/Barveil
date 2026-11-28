import Foundation

/// Visual source for a proxy status bar icon.
public enum ProxyCustomIconType: Codable, Equatable, Hashable, Sendable {
    case sfSymbol(String)
    case customImage(String)

    public var displayLabel: String {
        switch self {
        case .sfSymbol(let name):
            return "SF Symbol: \(name)"
        case .customImage(let path):
            return URL(fileURLWithPath: path).lastPathComponent
        }
    }
}

/// Behavior executed when the user left-clicks a proxy status bar icon.
public enum ProxyClickAction: Codable, Equatable, Hashable, Sendable {
    case forwardToOriginal
    case activateApp
    case openURL(String)

    public var displayName: String {
        switch self {
        case .forwardToOriginal:
            return "Forward to Original Icon"
        case .activateApp:
            return "Activate Application"
        case .openURL:
            return "Open Deep Link / URL"
        }
    }
}

/// Configuration binding a target application to a custom proxy `NSStatusItem`.
public struct ProxyIconConfig: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var targetBundleID: String
    public var targetAppName: String?
    /// Optional status item title/description hint used when a target app exposes multiple menu bar extras.
    public var targetItemTitle: String?
    /// Optional zero-based index hint used when a target app exposes multiple menu bar extras.
    public var targetItemIndex: Int?
    public var customIconType: ProxyCustomIconType
    public var isTemplate: Bool
    public var clickAction: ProxyClickAction
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        targetBundleID: String,
        targetAppName: String? = nil,
        targetItemTitle: String? = nil,
        targetItemIndex: Int? = nil,
        customIconType: ProxyCustomIconType,
        isTemplate: Bool = true,
        clickAction: ProxyClickAction = .forwardToOriginal,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.targetBundleID = targetBundleID
        self.targetAppName = targetAppName
        self.targetItemTitle = targetItemTitle
        self.targetItemIndex = targetItemIndex
        self.customIconType = customIconType
        self.isTemplate = isTemplate
        self.clickAction = clickAction
        self.isEnabled = isEnabled
    }
}
