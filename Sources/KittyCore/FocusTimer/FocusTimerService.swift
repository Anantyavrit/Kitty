import Foundation
import Observation

public enum FocusTimerPhase: String, Codable, Sendable, Equatable {
    case idle
    case focus
    case breakTime
}

public enum FocusTimerRunState: String, Codable, Sendable, Equatable {
    case stopped
    case running
    case paused
}

public struct FocusTimerConfig: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var focusMinutes: Int
    public var breakMinutes: Int
    public var autoAdvancePhases: Bool
    public var notifyOnCompletion: Bool

    public init(
        schemaVersion: Int = FocusTimerConfig.currentSchemaVersion,
        focusMinutes: Int = 25,
        breakMinutes: Int = 5,
        autoAdvancePhases: Bool = false,
        notifyOnCompletion: Bool = true
    ) {
        self.schemaVersion = schemaVersion
        self.focusMinutes = max(1, min(180, focusMinutes))
        self.breakMinutes = max(1, min(60, breakMinutes))
        self.autoAdvancePhases = autoAdvancePhases
        self.notifyOnCompletion = notifyOnCompletion
    }
}

@MainActor
@Observable
public final class FocusTimerService {
    public private(set) var config: FocusTimerConfig
    public private(set) var phase: FocusTimerPhase = .idle
    public private(set) var runState: FocusTimerRunState = .stopped
    public private(set) var remainingSeconds: TimeInterval
    public private(set) var completedCycles: Int = 0

    @ObservationIgnored
    private let clock: any PetClock
    @ObservationIgnored
    private var timer: Timer?
    @ObservationIgnored
    private var lastTickAt: Date?

    @ObservationIgnored
    public var onMoodPhaseChanged: ((FocusActivityPhase) -> Void)?
    @ObservationIgnored
    public var onFocusSessionCompleted: (() -> Void)?
    @ObservationIgnored
    public var onSendNotification: ((String, String) -> Void)?
    @ObservationIgnored
    public var onConfigChanged: ((FocusTimerConfig) -> Void)?

    public init(
        config: FocusTimerConfig = FocusTimerConfig(),
        clock: any PetClock = SystemPetClock()
    ) {
        self.config = config
        self.clock = clock
        self.remainingSeconds = TimeInterval(config.focusMinutes * 60)
    }

    public var formattedRemainingTime: String {
        let total = max(0, Int(ceil(remainingSeconds)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public func updateConfig(
        focusMinutes: Int? = nil,
        breakMinutes: Int? = nil,
        autoAdvancePhases: Bool? = nil,
        notifyOnCompletion: Bool? = nil
    ) {
        if let focusMinutes {
            config.focusMinutes = max(1, min(180, focusMinutes))
        }
        if let breakMinutes {
            config.breakMinutes = max(1, min(60, breakMinutes))
        }
        if let autoAdvancePhases {
            config.autoAdvancePhases = autoAdvancePhases
        }
        if let notifyOnCompletion {
            config.notifyOnCompletion = notifyOnCompletion
        }

        if runState == .stopped {
            remainingSeconds = TimeInterval((phase == .breakTime ? config.breakMinutes : config.focusMinutes) * 60)
        }
        onConfigChanged?(config)
    }

    public func startFocus() {
        phase = .focus
        runState = .running
        remainingSeconds = TimeInterval(config.focusMinutes * 60)
        lastTickAt = clock.now
        scheduleTimer()
        onMoodPhaseChanged?(.focusing)
    }

    public func startBreak() {
        phase = .breakTime
        runState = .running
        remainingSeconds = TimeInterval(config.breakMinutes * 60)
        lastTickAt = clock.now
        scheduleTimer()
        onMoodPhaseChanged?(.onBreak)
    }

    public func pause() {
        guard runState == .running else { return }
        advanceClock()
        runState = .paused
        stopTimerOnly()
        onMoodPhaseChanged?(.inactive)
    }

    public func resume() {
        guard runState == .paused else { return }
        runState = .running
        lastTickAt = clock.now
        scheduleTimer()
        onMoodPhaseChanged?(phase == .focus ? .focusing : (phase == .breakTime ? .onBreak : .inactive))
    }

    public func reset() {
        stopTimerOnly()
        phase = .idle
        runState = .stopped
        lastTickAt = nil
        remainingSeconds = TimeInterval(config.focusMinutes * 60)
        onMoodPhaseChanged?(.inactive)
    }

    public func teardown() {
        stopTimerOnly()
        lastTickAt = nil
        runState = .stopped
        phase = .idle
        onMoodPhaseChanged?(.inactive)
    }

    /// Advances the timer deterministically against `clock.now` (also called every 1s by live timer).
    public func advanceClock() {
        guard runState == .running else { return }
        let now = clock.now
        let dt = lastTickAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        lastTickAt = now
        guard dt > 0 else { return }

        remainingSeconds -= dt
        if remainingSeconds <= 0 {
            handlePhaseCompletion()
        }
    }

    private func handlePhaseCompletion() {
        switch phase {
        case .focus:
            completedCycles += 1
            if config.notifyOnCompletion {
                onSendNotification?("Focus Session Complete", "Great work! Time for a \(config.breakMinutes)-minute break.")
            }
            if config.autoAdvancePhases {
                onFocusSessionCompleted?()
                startBreak()
            } else {
                stopTimerOnly()
                runState = .stopped
                phase = .breakTime
                remainingSeconds = TimeInterval(config.breakMinutes * 60)
                onFocusSessionCompleted?()
            }

        case .breakTime:
            if config.notifyOnCompletion {
                onSendNotification?("Break Finished", "Ready for the next \(config.focusMinutes)-minute focus session.")
            }
            if config.autoAdvancePhases {
                startFocus()
            } else {
                stopTimerOnly()
                runState = .stopped
                phase = .idle
                remainingSeconds = TimeInterval(config.focusMinutes * 60)
                onMoodPhaseChanged?(.inactive)
            }

        case .idle:
            stopTimerOnly()
            runState = .stopped
        }
    }

    private func scheduleTimer() {
        stopTimerOnly()
        let newTimer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceClock()
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func stopTimerOnly() {
        timer?.invalidate()
        timer = nil
    }
}
