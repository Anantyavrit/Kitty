import AppKit
import Foundation
import Observation

/// Passively observes global mouse movement/click activity without blocking or modifying events.
@MainActor
@Observable
public final class MouseActivityMonitor {
    public private(set) var isRunning: Bool = false
    public private(set) var lastCursorLocation: CGPoint = NSEvent.mouseLocation

    @ObservationIgnored
    private var globalMonitor: Any?

    @ObservationIgnored
    public var onCursorMoved: ((CGPoint) -> Void)?

    public init() {}

    public func start() {
        stop()
        isRunning = true
        lastCursorLocation = NSEvent.mouseLocation

        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown]
        ) { [weak self] _ in
            let loc = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.lastCursorLocation = loc
                self.onCursorMoved?(loc)
            }
        }
    }

    public func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        isRunning = false
    }

    public var hasActiveMonitor: Bool {
        globalMonitor != nil
    }
}
