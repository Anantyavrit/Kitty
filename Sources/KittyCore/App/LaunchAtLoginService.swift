import AppKit
import Foundation
import Observation
import ServiceManagement

public enum LaunchAtLoginStatus: String, Sendable, Equatable {
    case notRegistered = "Off"
    case enabled = "Enabled"
    case requiresApproval = "Requires Approval in System Settings"
    case notFound = "Unavailable (Run from .app bundle)"
    case error = "Error"
}

@MainActor
public protocol MainAppLoginItemControlling: AnyObject {
    var status: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
}

@MainActor
public final class SystemMainAppLoginItemController: MainAppLoginItemControlling {
    public init() {}

    public var status: LaunchAtLoginStatus {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return .notFound
        }
        switch SMAppService.mainApp.status {
        case .notRegistered:
            return .notRegistered
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .notFound
        @unknown default:
            return .notFound
        }
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}

/// Manages "Launch Kitty at Login" strictly via `SMAppService.mainApp`.
/// Off by default; never creates a helper app, launch agent, or background daemon.
@MainActor
@Observable
public final class LaunchAtLoginService {
    public private(set) var systemStatus: LaunchAtLoginStatus = .notRegistered
    public private(set) var isDesiredEnabled: Bool = false
    public private(set) var lastDiagnosticMessage: String?

    @ObservationIgnored
    private let controller: MainAppLoginItemControlling

    public var onDesiredChanged: ((Bool) -> Void)?

    public init(
        desiredEnabled: Bool = false,
        controller: MainAppLoginItemControlling = SystemMainAppLoginItemController()
    ) {
        self.isDesiredEnabled = desiredEnabled
        self.controller = controller
        refreshStatus()
    }

    public func refreshStatus() {
        systemStatus = controller.status
        if isDesiredEnabled && (systemStatus == .notRegistered || systemStatus == .requiresApproval) {
            lastDiagnosticMessage = systemStatus == .requiresApproval
                ? "Launch at Login requires approval in System Settings → General → Login Items."
                : "Launch at Login is enabled in preferences but not registered with macOS. Use Repair Login Item to re-register."
        } else if systemStatus == .enabled {
            lastDiagnosticMessage = nil
        }
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        isDesiredEnabled = enabled
        onDesiredChanged?(enabled)
        lastDiagnosticMessage = nil

        do {
            if enabled {
                try controller.register()
            } else {
                try controller.unregister()
            }
            systemStatus = controller.status
            if enabled && systemStatus == .requiresApproval {
                lastDiagnosticMessage = "Approval needed in System Settings → General → Login Items → Allow in the Background."
            }
            return true
        } catch {
            systemStatus = controller.status
            lastDiagnosticMessage = "Could not \(enabled ? "enable" : "disable") Launch at Login: \(error.localizedDescription). Open System Settings → General → Login Items to manage Kitty manually."
            return false
        }
    }

    public func disableForExamShutdown() {
        isDesiredEnabled = false
        onDesiredChanged?(false)
        try? controller.unregister()
        systemStatus = controller.status
    }

    @discardableResult
    public func repairIfNeeded() -> Bool {
        guard isDesiredEnabled else { return true }
        return setEnabled(true)
    }

    public func openLoginItemsSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
