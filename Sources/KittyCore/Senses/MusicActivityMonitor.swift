import AppKit
import Foundation
import Observation

public enum MusicPlayerQueryResult: Sendable, Equatable {
    case notRunning
    case playing
    case pausedOrStopped
    case permissionDenied(String)
    case error(String)
}

@MainActor
public protocol MusicPlaybackQuerying: AnyObject {
    func queryPlayerState() -> MusicPlayerQueryResult
}

@MainActor
public final class AppleMusicScriptQuerier: MusicPlaybackQuerying {
    public init() {}

    public func queryPlayerState() -> MusicPlayerQueryResult {
        let isMusicRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.apple.Music"
        }
        guard isMusicRunning else {
            return .notRunning
        }

        // Queries only player state (playing/paused/stopped); never reads track, artist, or history.
        let source = "tell application id \"com.apple.Music\" to return (player state as string)"
        guard let script = NSAppleScript(source: source) else {
            return .error("Could not compile AppleScript for Music.")
        }

        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0
            let msg = (errorInfo[NSAppleScript.errorMessage] as? String) ?? "AppleScript error \(code)"
            if code == -1743 {
                return .permissionDenied(msg)
            }
            return .error(msg)
        }

        let stateString = descriptor.stringValue?.lowercased() ?? ""
        if stateString.contains("playing") {
            return .playing
        }
        return .pausedOrStopped
    }
}

@MainActor
@Observable
public final class MusicActivityMonitor {
    public private(set) var isRunning: Bool = false
    public private(set) var isMusicPlaying: Bool = false
    public private(set) var lastDiagnosticMessage: String?

    @ObservationIgnored
    private let permissionCoordinator: PermissionCoordinator
    @ObservationIgnored
    private let querier: MusicPlaybackQuerying
    @ObservationIgnored
    private var pollTimer: Timer?

    @ObservationIgnored
    public var onPlaybackChanged: ((Bool) -> Void)?
    @ObservationIgnored
    public var onPermissionDenied: ((String) -> Void)?

    public init(
        permissionCoordinator: PermissionCoordinator,
        querier: MusicPlaybackQuerying = AppleMusicScriptQuerier()
    ) {
        self.permissionCoordinator = permissionCoordinator
        self.querier = querier
    }

    public func start() {
        stop()
        isRunning = true
        lastDiagnosticMessage = nil
        pollNow()

        guard isRunning else { return }
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollNow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        isRunning = false
        if isMusicPlaying {
            isMusicPlaying = false
            onPlaybackChanged?(false)
        }
    }

    public var hasActivePollTimer: Bool {
        pollTimer != nil
    }

    public func pollNow() {
        guard isRunning else { return }
        let result = querier.queryPlayerState()
        switch result {
        case .playing:
            permissionCoordinator.markMusicAutomationGranted()
            if !isMusicPlaying {
                isMusicPlaying = true
                onPlaybackChanged?(true)
            }
        case .pausedOrStopped, .notRunning:
            if result == .pausedOrStopped {
                permissionCoordinator.markMusicAutomationGranted()
            }
            if isMusicPlaying {
                isMusicPlaying = false
                onPlaybackChanged?(false)
            }
        case .permissionDenied(let detail):
            permissionCoordinator.markMusicAutomationDenied(detail: detail)
            lastDiagnosticMessage = permissionCoordinator.lastDiagnosticMessage
            stop()
            onPermissionDenied?(detail)
        case .error(let detail):
            lastDiagnosticMessage = "Music check paused: \(detail)"
            if isMusicPlaying {
                isMusicPlaying = false
                onPlaybackChanged?(false)
            }
        }
    }
}
