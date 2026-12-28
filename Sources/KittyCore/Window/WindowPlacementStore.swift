import AppKit
import Foundation

public struct ScreenDescriptor: Sendable, Equatable {
    public let displayID: UInt32
    public let localizedName: String
    public let visibleFrame: CGRect
    public let isMain: Bool

    public init(displayID: UInt32, localizedName: String, visibleFrame: CGRect, isMain: Bool) {
        self.displayID = displayID
        self.localizedName = localizedName
        self.visibleFrame = visibleFrame
        self.isMain = isMain
    }
}

public struct WindowPlacement: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var displayID: UInt32
    public var screenName: String
    public var normalizedX: Double
    public var normalizedY: Double

    public init(
        schemaVersion: Int = WindowPlacement.currentSchemaVersion,
        displayID: UInt32,
        screenName: String,
        normalizedX: Double,
        normalizedY: Double
    ) {
        self.schemaVersion = schemaVersion
        self.displayID = displayID
        self.screenName = screenName
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.schemaVersion = max(1, min(version, Self.currentSchemaVersion))
        self.displayID = try container.decodeIfPresent(UInt32.self, forKey: .displayID) ?? 0
        self.screenName = try container.decodeIfPresent(String.self, forKey: .screenName) ?? ""
        self.normalizedX = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .normalizedX) ?? 0.9)
        self.normalizedY = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .normalizedY) ?? 0.05)
    }

    static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1.0, max(0.0, value))
    }
}

public enum WindowPlacementCalculator {
    public static func defaultOrigin(in visibleFrame: CGRect, petSize: CGSize, margin: CGFloat = 24) -> CGPoint {
        let minX = visibleFrame.minX
        let maxX = max(minX, visibleFrame.maxX - petSize.width)
        let minY = visibleFrame.minY
        let maxY = max(minY, visibleFrame.maxY - petSize.height)

        let rawX = visibleFrame.maxX - petSize.width - margin
        let rawY = visibleFrame.minY + margin
        return CGPoint(
            x: min(maxX, max(minX, rawX)),
            y: min(maxY, max(minY, rawY))
        )
    }

    public static func resolveOrigin(
        for placement: WindowPlacement?,
        petSize: CGSize,
        screens: [ScreenDescriptor]
    ) -> (origin: CGPoint, screen: ScreenDescriptor?) {
        guard !screens.isEmpty else {
            return (.zero, nil)
        }

        let mainScreen = screens.first(where: \.isMain) ?? screens[0]

        guard let placement else {
            return (defaultOrigin(in: mainScreen.visibleFrame, petSize: petSize), mainScreen)
        }

        let targetScreen: ScreenDescriptor
        if placement.displayID != 0,
           let exact = screens.first(where: { $0.displayID == placement.displayID }) {
            targetScreen = exact
        } else if !placement.screenName.isEmpty,
                  let named = screens.first(where: { $0.localizedName == placement.screenName }) {
            targetScreen = named
        } else {
            targetScreen = mainScreen
        }

        let vf = targetScreen.visibleFrame
        let availableWidth = max(0, vf.width - petSize.width)
        let availableHeight = max(0, vf.height - petSize.height)
        let nx = WindowPlacement.clampUnit(placement.normalizedX)
        let ny = WindowPlacement.clampUnit(placement.normalizedY)

        let origin = CGPoint(
            x: round(vf.minX + nx * availableWidth),
            y: round(vf.minY + ny * availableHeight)
        )
        return (origin, targetScreen)
    }

    public static func clampOrigin(
        _ origin: CGPoint,
        petSize: CGSize,
        screens: [ScreenDescriptor]
    ) -> (origin: CGPoint, screen: ScreenDescriptor?) {
        guard !screens.isEmpty else {
            return (origin, nil)
        }
        let center = CGPoint(x: origin.x + petSize.width * 0.5, y: origin.y + petSize.height * 0.5)
        let screen = bestScreen(forPoint: center, frame: CGRect(origin: origin, size: petSize), screens: screens)
        let vf = screen.visibleFrame
        let minX = vf.minX
        let maxX = max(minX, vf.maxX - petSize.width)
        let minY = vf.minY
        let maxY = max(minY, vf.maxY - petSize.height)
        let clamped = CGPoint(
            x: min(maxX, max(minX, origin.x)),
            y: min(maxY, max(minY, origin.y))
        )
        return (clamped, screen)
    }

    public static func placement(
        fromFrame frame: CGRect,
        screens: [ScreenDescriptor]
    ) -> WindowPlacement? {
        guard !screens.isEmpty else { return nil }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let screen = bestScreen(forPoint: center, frame: frame, screens: screens)
        let vf = screen.visibleFrame
        let availableWidth = max(1.0, vf.width - frame.width)
        let availableHeight = max(1.0, vf.height - frame.height)
        let nx = WindowPlacement.clampUnit((frame.minX - vf.minX) / availableWidth)
        let ny = WindowPlacement.clampUnit((frame.minY - vf.minY) / availableHeight)
        return WindowPlacement(
            displayID: screen.displayID,
            screenName: screen.localizedName,
            normalizedX: nx,
            normalizedY: ny
        )
    }

    private static func bestScreen(forPoint point: CGPoint, frame: CGRect, screens: [ScreenDescriptor]) -> ScreenDescriptor {
        if let containing = screens.first(where: { $0.visibleFrame.contains(point) }) {
            return containing
        }
        var bestScreen = screens.first(where: \.isMain) ?? screens[0]
        var bestArea: CGFloat = 0
        for screen in screens {
            let intersection = screen.visibleFrame.intersection(frame)
            if !intersection.isNull {
                let area = intersection.width * intersection.height
                if area > bestArea {
                    bestArea = area
                    bestScreen = screen
                }
            }
        }
        if bestArea > 0 {
            return bestScreen
        }

        // Nearest screen center fallback.
        var minDist = CGFloat.greatestFiniteMagnitude
        for screen in screens {
            let dx = screen.visibleFrame.midX - point.x
            let dy = screen.visibleFrame.midY - point.y
            let dist = dx * dx + dy * dy
            if dist < minDist {
                minDist = dist
                bestScreen = screen
            }
        }
        return bestScreen
    }
}

@MainActor
public final class WindowPlacementStore {
    private let userDefaults: UserDefaults
    private let storageKey = "dev.kitty.windowPlacement.v1"

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public func load() -> WindowPlacement? {
        guard let data = userDefaults.data(forKey: storageKey) else {
            return nil
        }
        do {
            var placement = try JSONDecoder().decode(WindowPlacement.self, from: data)
            if placement.schemaVersion != WindowPlacement.currentSchemaVersion {
                placement.schemaVersion = WindowPlacement.currentSchemaVersion
                save(placement)
            }
            return placement
        } catch {
            return nil
        }
    }

    public func save(_ placement: WindowPlacement) {
        var normalized = placement
        normalized.schemaVersion = WindowPlacement.currentSchemaVersion
        if let data = try? JSONEncoder().encode(normalized) {
            userDefaults.set(data, forKey: storageKey)
        }
    }

    public func clear() {
        userDefaults.removeObject(forKey: storageKey)
    }

    public static func currentScreens() -> [ScreenDescriptor] {
        let mainID = NSScreen.main?.kittyDisplayID
        return NSScreen.screens.map { screen in
            let id = screen.kittyDisplayID
            return ScreenDescriptor(
                displayID: id,
                localizedName: screen.localizedName,
                visibleFrame: screen.visibleFrame,
                isMain: id != 0 && id == mainID
            )
        }
    }
}

public extension NSScreen {
    var kittyDisplayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
