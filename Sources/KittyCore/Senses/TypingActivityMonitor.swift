import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
public final class TypingActivityMonitor {
    public private(set) var isRunning: Bool = false
    public private(set) var lastDiagnosticMessage: String?

    @ObservationIgnored
    private let permissionCoordinator: PermissionCoordinator
    @ObservationIgnored
    private var eventTap: CFMachPort?
    @ObservationIgnored
    private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored
    private var lastSignalTimestamp: Date = .distantPast

    @ObservationIgnored
    public var onTypingDetected: (() -> Void)?

    public init(permissionCoordinator: PermissionCoordinator) {
        self.permissionCoordinator = permissionCoordinator
    }

    @discardableResult
    public func start(requestPermissionIfNeeded: Bool) -> Bool {
        stop()
        lastDiagnosticMessage = nil

        let authorized: Bool
        if requestPermissionIfNeeded {
            authorized = permissionCoordinator.ensureInputMonitoringPermission()
        } else {
            authorized = CGPreflightListenEventAccess()
            permissionCoordinator.refreshInputMonitoringStatusWithoutPrompting()
        }

        guard authorized else {
            lastDiagnosticMessage = permissionCoordinator.lastDiagnosticMessage
                ?? "Input Monitoring permission is unavailable; typing reactions are disabled."
            isRunning = false
            return false
        }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard type == .keyDown, let refcon else {
                    return Unmanaged.passUnretained(event)
                }
                // Intentionally ignore keyCode/characters and discard event identity immediately.
                let monitor = Unmanaged<TypingActivityMonitor>.fromOpaque(refcon).takeUnretainedValue()
                Task { @MainActor [weak monitor] in
                    monitor?.emitThrottledTypingSignal()
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: userInfo
        ) else {
            lastDiagnosticMessage = "Could not create passive keyboard activity tap. Typing reactions are disabled."
            isRunning = false
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
        isRunning = true
        return true
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        isRunning = false
    }

    public var hasActiveEventTap: Bool {
        eventTap != nil
    }

    private func emitThrottledTypingSignal() {
        guard isRunning else { return }
        let now = Date()
        // Throttle bursts to ~3 Hz to avoid spamming state machine ticks.
        if now.timeIntervalSince(lastSignalTimestamp) >= 0.30 {
            lastSignalTimestamp = now
            onTypingDetected?()
        }
    }
}
