import AppKit
import CoreGraphics
import Foundation
import Observation
@preconcurrency import UserNotifications

public enum OptionalPermissionStatus: String, Sendable, Equatable {
    case notDetermined = "Not Requested"
    case granted = "Granted"
    case denied = "Denied"
    case unavailable = "Unavailable"
}

@MainActor
@Observable
public final class PermissionCoordinator {
    public private(set) var screenRecordingStatus: OptionalPermissionStatus = .notDetermined
    public private(set) var notificationStatus: OptionalPermissionStatus = .notDetermined
    public private(set) var shortcutsAutomationStatus: OptionalPermissionStatus = .notDetermined
    public private(set) var musicAutomationStatus: OptionalPermissionStatus = .notDetermined
    public private(set) var inputMonitoringStatus: OptionalPermissionStatus = .notDetermined
    public private(set) var lastDiagnosticMessage: String?

    public init() {}

    /// Passive status refresh without prompting the user.
    public func refreshStatusesWithoutPrompting() async {
        screenRecordingStatus = CGPreflightScreenCaptureAccess() ? .granted : .notDetermined
        refreshInputMonitoringStatusWithoutPrompting()

        guard hasBundleIdentifier else {
            notificationStatus = .unavailable
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = Self.mapAuthorizationStatus(settings.authorizationStatus)
    }

    public func refreshInputMonitoringStatusWithoutPrompting() {
        inputMonitoringStatus = CGPreflightListenEventAccess() ? .granted : .notDetermined
    }

    /// Checks Input Monitoring and only prompts when user explicitly enables Typing Reactions.
    public func ensureInputMonitoringPermission() -> Bool {
        if CGPreflightListenEventAccess() {
            inputMonitoringStatus = .granted
            return true
        }
        let granted = CGRequestListenEventAccess()
        inputMonitoringStatus = granted ? .granted : .denied
        if !granted {
            lastDiagnosticMessage = "Input Monitoring permission is unavailable. Enable Kitty in System Settings → Privacy & Security → Input Monitoring to react to typing activity."
        }
        return granted
    }

    /// Checks Screen Recording permission and only triggers the macOS prompt when explicitly requested by user action.
    public func ensureScreenCapturePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            screenRecordingStatus = .granted
            return true
        }
        let granted = CGRequestScreenCaptureAccess()
        screenRecordingStatus = granted ? .granted : .denied
        if !granted {
            lastDiagnosticMessage = "Screen Recording permission is required for screenshots. Enable Kitty in System Settings → Privacy & Security → Screen & System Audio Recording, then try again."
        }
        return granted
    }

    /// Requests local notification authorization only when user explicitly enables a notification feature.
    public func requestNotificationPermissionIfNeeded() async -> Bool {
        guard hasBundleIdentifier else {
            notificationStatus = .unavailable
            lastDiagnosticMessage = "Notifications require running Kitty as a bundled .app."
            return false
        }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let mapped = Self.mapAuthorizationStatus(settings.authorizationStatus)
        if mapped == .granted {
            notificationStatus = .granted
            return true
        }
        if mapped == .denied {
            notificationStatus = .denied
            lastDiagnosticMessage = "Notifications are disabled for Kitty. Enable them in System Settings → Notifications → Kitty."
            return false
        }

        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            notificationStatus = granted ? .granted : .denied
            if !granted {
                lastDiagnosticMessage = "Notification permission was denied. Kitty will still show visual alerts without system banners."
            }
            return granted
        } catch {
            notificationStatus = .denied
            lastDiagnosticMessage = "Could not request notification permission: \(error.localizedDescription)"
            return false
        }
    }

    public func markShortcutsAutomationGranted() {
        shortcutsAutomationStatus = .granted
    }

    public func markShortcutsAutomationDenied(detail: String) {
        shortcutsAutomationStatus = .denied
        lastDiagnosticMessage = "Automation permission for Shortcuts Events was denied (\(detail)). Enable Kitty in System Settings → Privacy & Security → Automation."
    }

    public func markMusicAutomationGranted() {
        musicAutomationStatus = .granted
    }

    public func markMusicAutomationDenied(detail: String) {
        musicAutomationStatus = .denied
        lastDiagnosticMessage = "Automation permission for Apple Music was denied (\(detail)). Enable Kitty in System Settings → Privacy & Security → Automation."
    }

    public func openSystemSettingsPrivacyScreenCapture() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openSystemSettingsInputMonitoring() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openSystemSettingsNotifications() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openSystemSettingsAutomation() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    private var hasBundleIdentifier: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return !id.isEmpty
    }

    private static func mapAuthorizationStatus(_ status: UNAuthorizationStatus) -> OptionalPermissionStatus {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return .granted
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .unavailable
        }
    }
}
