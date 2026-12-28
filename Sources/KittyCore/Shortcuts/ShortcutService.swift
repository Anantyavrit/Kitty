import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

public enum ShortcutKind: Codable, Sendable, Equatable {
    case openApp(appPath: String, bundleIdentifier: String?)
    case openURL(urlString: String)
    case appleShortcut(shortcutName: String)

    public var kindLabel: String {
        switch self {
        case .openApp: return "App"
        case .openURL: return "URL"
        case .appleShortcut: return "Apple Shortcut"
        }
    }

    public var targetSummary: String {
        switch self {
        case .openApp(let path, _):
            return URL(fileURLWithPath: path).lastPathComponent
        case .openURL(let urlString):
            return urlString
        case .appleShortcut(let name):
            return name
        }
    }
}

public struct KittyShortcut: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var kind: ShortcutKind
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        kind: ShortcutKind,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.createdAt = createdAt
    }
}

public enum ShortcutExecutionError: LocalizedError, Equatable, Sendable {
    case invalidTitle
    case appNotFound(String)
    case invalidURL(String)
    case emptyShortcutName
    case automationPermissionDenied(String)
    case appleShortcutFailed(String)
    case shortcutNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidTitle:
            return "Shortcut title must not be empty."
        case .appNotFound(let path):
            return "Application could not be found at '\(path)'."
        case .invalidURL(let raw):
            return "Invalid URL '\(raw)'. Use a valid URL with a scheme such as https://."
        case .emptyShortcutName:
            return "Apple Shortcut name must not be empty."
        case .automationPermissionDenied(let detail):
            return "Automation permission for Shortcuts Events is unavailable: \(detail) Enable Kitty in System Settings → Privacy & Security → Automation."
        case .appleShortcutFailed(let detail):
            return "Could not run Apple Shortcut: \(detail)"
        case .shortcutNotFound:
            return "Shortcut entry no longer exists."
        }
    }
}

@MainActor
public protocol AppLaunching: AnyObject {
    func launchApp(at url: URL) async throws
}

@MainActor
public protocol URLOpening: AnyObject {
    func openURL(_ url: URL) -> Bool
}

@MainActor
public protocol AppleShortcutExecuting: AnyObject {
    func runShortcut(named name: String) throws
}

@MainActor
public final class WorkspaceAppLauncher: AppLaunching {
    public init() {}

    public func launchApp(at url: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

@MainActor
public final class WorkspaceURLOpener: URLOpening {
    public init() {}

    public func openURL(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
}

/// Executes Apple Shortcuts strictly via Apple's supported "Shortcuts Events" scripting target.
/// Never invokes fragile UI automation and never performs network requests.
@MainActor
public final class ShortcutsEventsExecutor: AppleShortcutExecuting {
    public init() {}

    public func runShortcut(named name: String) throws {
        let escaped = Self.escapeAppleScriptString(name)
        let source = "tell application id \"com.apple.shortcuts.events\" to run shortcut \"\(escaped)\""
        guard let script = NSAppleScript(source: source) else {
            throw ShortcutExecutionError.appleShortcutFailed("Could not compile AppleScript for Shortcuts Events.")
        }

        var errorInfo: NSDictionary?
        _ = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0
            let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? "Unknown AppleScript error (\(code))."
            if code == -1743 { // errAEEventNotPermitted
                throw ShortcutExecutionError.automationPermissionDenied(message)
            }
            throw ShortcutExecutionError.appleShortcutFailed(message)
        }
    }

    public static func escapeAppleScriptString(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

@MainActor
@Observable
public final class ShortcutService {
    public static let currentSchemaVersion = 1

    public private(set) var shortcuts: [KittyShortcut] = []
    public private(set) var lastStatusMessage: String?
    public private(set) var lastErrorMessage: String?

    @ObservationIgnored
    private let storageURL: URL
    @ObservationIgnored
    private let permissionCoordinator: PermissionCoordinator
    @ObservationIgnored
    private let appLauncher: AppLaunching
    @ObservationIgnored
    private let urlOpener: URLOpening
    @ObservationIgnored
    private let appleShortcutExecutor: AppleShortcutExecuting

    @ObservationIgnored
    public var onShortcutExecuted: ((KittyShortcut) -> Void)?
    @ObservationIgnored
    public var onShortcutFailed: ((KittyShortcut, ShortcutExecutionError) -> Void)?

    public init(
        storageURL: URL = ShortcutService.defaultStorageURL(),
        permissionCoordinator: PermissionCoordinator,
        appLauncher: AppLaunching = WorkspaceAppLauncher(),
        urlOpener: URLOpening = WorkspaceURLOpener(),
        appleShortcutExecutor: AppleShortcutExecuting = ShortcutsEventsExecutor()
    ) {
        self.storageURL = storageURL
        self.permissionCoordinator = permissionCoordinator
        self.appLauncher = appLauncher
        self.urlOpener = urlOpener
        self.appleShortcutExecutor = appleShortcutExecutor
        load()
    }

    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Kitty", isDirectory: true)
            .appendingPathComponent("shortcuts.json", isDirectory: false)
    }

    @discardableResult
    public func chooseApplicationURL() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose an Application"
        panel.message = "Select a macOS application (.app) to launch from Kitty's Shortcuts menu."
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    @discardableResult
    public func addAppShortcut(title: String, appURL: URL) throws -> KittyShortcut {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty
            ? appURL.deletingPathExtension().lastPathComponent
            : cleanTitle
        guard !resolvedTitle.isEmpty else {
            throw ShortcutExecutionError.invalidTitle
        }
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            throw ShortcutExecutionError.appNotFound(appURL.path)
        }
        let bundleID = Bundle(url: appURL)?.bundleIdentifier
        let shortcut = KittyShortcut(
            title: resolvedTitle,
            kind: .openApp(appPath: appURL.path, bundleIdentifier: bundleID)
        )
        shortcuts.append(shortcut)
        save()
        lastErrorMessage = nil
        lastStatusMessage = "Added app shortcut '\(shortcut.title)'."
        return shortcut
    }

    @discardableResult
    public func addURLShortcut(title: String, urlString: String) throws -> KittyShortcut {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            throw ShortcutExecutionError.invalidTitle
        }
        guard let parsed = Self.validatedExternalURL(from: cleanURL) else {
            throw ShortcutExecutionError.invalidURL(cleanURL)
        }
        let shortcut = KittyShortcut(
            title: cleanTitle,
            kind: .openURL(urlString: parsed.absoluteString)
        )
        shortcuts.append(shortcut)
        save()
        lastErrorMessage = nil
        lastStatusMessage = "Added URL shortcut '\(shortcut.title)'."
        return shortcut
    }

    @discardableResult
    public func addAppleShortcut(title: String, shortcutName: String) throws -> KittyShortcut {
        let cleanName = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw ShortcutExecutionError.emptyShortcutName
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? cleanName : cleanTitle
        let shortcut = KittyShortcut(
            title: finalTitle,
            kind: .appleShortcut(shortcutName: cleanName)
        )
        shortcuts.append(shortcut)
        save()
        lastErrorMessage = nil
        lastStatusMessage = "Added Apple Shortcut '\(shortcut.title)'."
        return shortcut
    }

    public func removeShortcut(id: UUID) {
        shortcuts.removeAll { $0.id == id }
        save()
    }

    public func clearAll() {
        shortcuts.removeAll()
        lastStatusMessage = nil
        lastErrorMessage = nil
        try? FileManager.default.removeItem(at: storageURL)
    }

    @discardableResult
    public func runShortcut(id: UUID) async -> Result<Void, ShortcutExecutionError> {
        guard let shortcut = shortcuts.first(where: { $0.id == id }) else {
            lastErrorMessage = ShortcutExecutionError.shortcutNotFound.localizedDescription
            return .failure(.shortcutNotFound)
        }

        lastErrorMessage = nil

        switch shortcut.kind {
        case .openApp(let appPath, let bundleID):
            let candidateURL = URL(fileURLWithPath: appPath)
            let resolvedURL: URL?
            if FileManager.default.fileExists(atPath: candidateURL.path) {
                resolvedURL = candidateURL
            } else if let bundleID {
                resolvedURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            } else {
                resolvedURL = nil
            }

            guard let targetURL = resolvedURL else {
                let err = ShortcutExecutionError.appNotFound(appPath)
                lastErrorMessage = err.localizedDescription
                onShortcutFailed?(shortcut, err)
                return .failure(err)
            }

            do {
                try await appLauncher.launchApp(at: targetURL)
                lastStatusMessage = "Opened \(shortcut.title)."
                onShortcutExecuted?(shortcut)
                return .success(())
            } catch {
                let err = ShortcutExecutionError.appNotFound(error.localizedDescription)
                lastErrorMessage = err.localizedDescription
                onShortcutFailed?(shortcut, err)
                return .failure(err)
            }

        case .openURL(let urlString):
            guard let url = Self.validatedExternalURL(from: urlString) else {
                let err = ShortcutExecutionError.invalidURL(urlString)
                lastErrorMessage = err.localizedDescription
                onShortcutFailed?(shortcut, err)
                return .failure(err)
            }
            // Opens URL via macOS only; Kitty never fetches or inspects URL content.
            if urlOpener.openURL(url) {
                lastStatusMessage = "Opened \(shortcut.title)."
                onShortcutExecuted?(shortcut)
                return .success(())
            } else {
                let err = ShortcutExecutionError.invalidURL(urlString)
                lastErrorMessage = err.localizedDescription
                onShortcutFailed?(shortcut, err)
                return .failure(err)
            }

        case .appleShortcut(let shortcutName):
            let cleanName = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else {
                let err = ShortcutExecutionError.emptyShortcutName
                lastErrorMessage = err.localizedDescription
                onShortcutFailed?(shortcut, err)
                return .failure(err)
            }

            do {
                try appleShortcutExecutor.runShortcut(named: cleanName)
                permissionCoordinator.markShortcutsAutomationGranted()
                lastStatusMessage = "Ran Apple Shortcut '\(cleanName)'."
                onShortcutExecuted?(shortcut)
                return .success(())
            } catch let err as ShortcutExecutionError {
                if case .automationPermissionDenied(let detail) = err {
                    permissionCoordinator.markShortcutsAutomationDenied(detail: detail)
                }
                lastErrorMessage = err.localizedDescription
                onShortcutFailed?(shortcut, err)
                return .failure(err)
            } catch {
                let err = ShortcutExecutionError.appleShortcutFailed(error.localizedDescription)
                lastErrorMessage = err.localizedDescription
                onShortcutFailed?(shortcut, err)
                return .failure(err)
            }
        }
    }

    public static func validatedExternalURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              !scheme.isEmpty,
              scheme != "file",
              let url = components.url else {
            return nil
        }
        if (scheme == "http" || scheme == "https"), (components.host ?? "").isEmpty {
            return nil
        }
        return url
    }

    // MARK: - Persistence & Migration

    private struct PersistedShortcuts: Codable {
        let schemaVersion: Int?
        let shortcuts: [KittyShortcut]
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL),
              let payload = try? JSONDecoder().decode(PersistedShortcuts.self, from: data) else {
            return
        }
        shortcuts = payload.shortcuts
        if (payload.schemaVersion ?? 0) != Self.currentSchemaVersion {
            save()
        }
    }

    private func save() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = PersistedShortcuts(schemaVersion: Self.currentSchemaVersion, shortcuts: shortcuts)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: storageURL, options: [.atomic])
        }
    }
}
