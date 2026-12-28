import Foundation

public struct KittyPreferences: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 6
    public static let defaultPetDisplaySize: Double = 160.0

    public var schemaVersion: Int
    public var selectedSkinID: String
    public var petDisplaySize: Double
    public var isPetHidden: Bool
    public var isFollowModeEnabled: Bool
    public var isAutonomousBehaviorEnabled: Bool
    public var screenshotFolderPath: String?
    public var includeKittyInScreenshots: Bool
    public var clipboardPersistenceEnabled: Bool
    public var focusTimerConfig: FocusTimerConfig
    public var typingReactionsEnabled: Bool
    public var musicReactionsEnabled: Bool
    public var isSoundMuted: Bool
    public var launchAtLoginDesired: Bool
    public var hasAskedLaunchAtLoginSetup: Bool

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case selectedSkinID
        case petDisplaySize
        case displayScale
        case isPetHidden
        case isFollowModeEnabled
        case isAutonomousBehaviorEnabled
        case screenshotFolderPath
        case includeKittyInScreenshots
        case clipboardPersistenceEnabled
        case focusTimerConfig
        case typingReactionsEnabled
        case musicReactionsEnabled
        case isSoundMuted
        case launchAtLoginDesired
        case hasAskedLaunchAtLoginSetup
    }

    public init(
        schemaVersion: Int = KittyPreferences.currentSchemaVersion,
        selectedSkinID: String = "built-in-placeholder",
        petDisplaySize: Double = KittyPreferences.defaultPetDisplaySize,
        isPetHidden: Bool = false,
        isFollowModeEnabled: Bool = false,
        isAutonomousBehaviorEnabled: Bool = true,
        screenshotFolderPath: String? = nil,
        includeKittyInScreenshots: Bool = false,
        clipboardPersistenceEnabled: Bool = false,
        focusTimerConfig: FocusTimerConfig = FocusTimerConfig(),
        typingReactionsEnabled: Bool = false,
        musicReactionsEnabled: Bool = false,
        isSoundMuted: Bool = false,
        launchAtLoginDesired: Bool = false,
        hasAskedLaunchAtLoginSetup: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.selectedSkinID = selectedSkinID
        self.petDisplaySize = Self.clampDisplaySize(petDisplaySize)
        self.isPetHidden = isPetHidden
        self.isFollowModeEnabled = isFollowModeEnabled
        self.isAutonomousBehaviorEnabled = isAutonomousBehaviorEnabled
        self.screenshotFolderPath = screenshotFolderPath
        self.includeKittyInScreenshots = includeKittyInScreenshots
        self.clipboardPersistenceEnabled = clipboardPersistenceEnabled
        self.focusTimerConfig = focusTimerConfig
        self.typingReactionsEnabled = typingReactionsEnabled
        self.musicReactionsEnabled = musicReactionsEnabled
        self.isSoundMuted = isSoundMuted
        self.launchAtLoginDesired = launchAtLoginDesired
        self.hasAskedLaunchAtLoginSetup = hasAskedLaunchAtLoginSetup
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.schemaVersion = max(1, min(version, Self.currentSchemaVersion))
        self.selectedSkinID = try container.decodeIfPresent(String.self, forKey: .selectedSkinID) ?? "built-in-placeholder"

        if let savedSize = try container.decodeIfPresent(Double.self, forKey: .petDisplaySize) {
            self.petDisplaySize = Self.clampDisplaySize(savedSize)
        } else if let legacyScale = try container.decodeIfPresent(Double.self, forKey: .displayScale) {
            let migrated = abs(legacyScale - 3.0) < 0.05 ? Self.defaultPetDisplaySize : legacyScale * 32.0
            self.petDisplaySize = Self.clampDisplaySize(migrated)
        } else {
            self.petDisplaySize = Self.defaultPetDisplaySize
        }

        self.isPetHidden = try container.decodeIfPresent(Bool.self, forKey: .isPetHidden) ?? false
        self.isFollowModeEnabled = try container.decodeIfPresent(Bool.self, forKey: .isFollowModeEnabled) ?? false
        self.isAutonomousBehaviorEnabled = try container.decodeIfPresent(Bool.self, forKey: .isAutonomousBehaviorEnabled) ?? true
        self.screenshotFolderPath = try container.decodeIfPresent(String.self, forKey: .screenshotFolderPath)
        self.includeKittyInScreenshots = try container.decodeIfPresent(Bool.self, forKey: .includeKittyInScreenshots) ?? false
        self.clipboardPersistenceEnabled = try container.decodeIfPresent(Bool.self, forKey: .clipboardPersistenceEnabled) ?? false
        self.focusTimerConfig = try container.decodeIfPresent(FocusTimerConfig.self, forKey: .focusTimerConfig) ?? FocusTimerConfig()
        self.typingReactionsEnabled = try container.decodeIfPresent(Bool.self, forKey: .typingReactionsEnabled) ?? false
        self.musicReactionsEnabled = try container.decodeIfPresent(Bool.self, forKey: .musicReactionsEnabled) ?? false
        self.isSoundMuted = try container.decodeIfPresent(Bool.self, forKey: .isSoundMuted) ?? false
        self.launchAtLoginDesired = try container.decodeIfPresent(Bool.self, forKey: .launchAtLoginDesired) ?? false
        self.hasAskedLaunchAtLoginSetup = try container.decodeIfPresent(Bool.self, forKey: .hasAskedLaunchAtLoginSetup) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(selectedSkinID, forKey: .selectedSkinID)
        try container.encode(petDisplaySize, forKey: .petDisplaySize)
        try container.encode(isPetHidden, forKey: .isPetHidden)
        try container.encode(isFollowModeEnabled, forKey: .isFollowModeEnabled)
        try container.encode(isAutonomousBehaviorEnabled, forKey: .isAutonomousBehaviorEnabled)
        try container.encodeIfPresent(screenshotFolderPath, forKey: .screenshotFolderPath)
        try container.encode(includeKittyInScreenshots, forKey: .includeKittyInScreenshots)
        try container.encode(clipboardPersistenceEnabled, forKey: .clipboardPersistenceEnabled)
        try container.encode(focusTimerConfig, forKey: .focusTimerConfig)
        try container.encode(typingReactionsEnabled, forKey: .typingReactionsEnabled)
        try container.encode(musicReactionsEnabled, forKey: .musicReactionsEnabled)
        try container.encode(isSoundMuted, forKey: .isSoundMuted)
        try container.encode(launchAtLoginDesired, forKey: .launchAtLoginDesired)
        try container.encode(hasAskedLaunchAtLoginSetup, forKey: .hasAskedLaunchAtLoginSetup)
    }

    public static func clampDisplaySize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultPetDisplaySize }
        return max(64.0, min(320.0, value))
    }
}

@MainActor
public final class LocalPreferencesStore {
    private let userDefaults: UserDefaults
    private let storageKey = "dev.kitty.localPreferences.v1"

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public func load() -> KittyPreferences {
        guard let data = userDefaults.data(forKey: storageKey) else {
            return KittyPreferences()
        }
        do {
            var prefs = try JSONDecoder().decode(KittyPreferences.self, from: data)
            if prefs.schemaVersion != KittyPreferences.currentSchemaVersion {
                prefs.schemaVersion = KittyPreferences.currentSchemaVersion
                save(prefs)
            }
            return prefs
        } catch {
            return KittyPreferences()
        }
    }

    public func save(_ preferences: KittyPreferences) {
        var normalized = preferences
        normalized.schemaVersion = KittyPreferences.currentSchemaVersion
        normalized.petDisplaySize = KittyPreferences.clampDisplaySize(normalized.petDisplaySize)
        if let data = try? JSONEncoder().encode(normalized) {
            userDefaults.set(data, forKey: storageKey)
        }
    }

    public func resetAll() {
        userDefaults.removeObject(forKey: storageKey)
    }
}
