import Foundation

public enum EnergyTier: Int, Comparable, Sendable, Equatable {
    case veryLow = 0
    case low = 1
    case medium = 2
    case high = 3

    public static func < (lhs: EnergyTier, rhs: EnergyTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum FocusContext: String, Sendable, Equatable {
    case none
    case typing
    case focusSession
    case focusBreak
}

public enum ActivityCategory: String, Sendable, Equatable {
    case none
    case idle
    case moving
    case typing
    case mouseInteraction
    case music
    case focus
    case fileHolder
    case alert
    case sleeping
    case sulking
}

public enum SleepLifecyclePhase: String, Sendable, Equatable {
    case awake
    case yawning
    case settling
    case sleeping
    case waking
}

/// Transparent, deterministic internal personality values simulating cat-like behavior.
/// Never reads or stores keyboard identity, clipboard text, file contents, or song titles.
public struct CatPersonalityValues: Sendable, Equatable {
    public static let neutralHappiness: Double = 0.50

    public var energy: Double
    public var happiness: Double
    public var stimulation: Double
    public var frustration: Double
    public var socialNeed: Double
    public var alertness: Double
    public var focusContext: FocusContext
    public var currentActivity: ActivityCategory

    public init(
        energy: Double = 0.85,
        happiness: Double = 0.55,
        stimulation: Double = 0.20,
        frustration: Double = 0.0,
        socialNeed: Double = 0.20,
        alertness: Double = 0.0,
        focusContext: FocusContext = .none,
        currentActivity: ActivityCategory = .idle
    ) {
        self.energy = Self.clamp01(energy)
        self.happiness = Self.clamp01(happiness)
        self.stimulation = Self.clamp01(stimulation)
        self.frustration = Self.clamp01(frustration)
        self.socialNeed = Self.clamp01(socialNeed)
        self.alertness = Self.clamp01(alertness)
        self.focusContext = focusContext
        self.currentActivity = currentActivity
    }

    public var energyTier: EnergyTier {
        if energy < 0.15 { return .veryLow }
        if energy < 0.35 { return .low }
        if energy < 0.65 { return .medium }
        return .high
    }

    public mutating func applyTimeStep(
        deltaTime: TimeInterval,
        currentState: PetState,
        isLongIdle: Bool,
        isFocusQuietWork: Bool,
        isSulking: Bool
    ) {
        guard deltaTime > 0 else { return }
        let dt = min(10.0, deltaTime)

        // Gradual energy changes
        switch currentState {
        case .walk:
            energy -= 0.008 * dt
        case .chase:
            energy -= 0.022 * dt
        case .dance:
            energy -= 0.012 * dt
        case .jump:
            energy -= 0.018 * dt
        case .sleep:
            energy += 0.030 * dt
        case .idle:
            energy += (isLongIdle ? 0.015 : 0.006) * dt
        case .work:
            energy += (isFocusQuietWork ? 0.008 : 0.002) * dt
        case .happy, .angry, .alert:
            break
        }

        // Happiness slowly decays toward neutral 0.50
        let happinessDiff = Self.neutralHappiness - happiness
        happiness += happinessDiff * min(1.0, 0.015 * dt)

        // Stimulation decays when calm
        if currentState == .idle || currentState == .sleep {
            stimulation -= 0.025 * dt
        } else if currentState == .work {
            stimulation -= 0.008 * dt
        }

        // Frustration decays slowly when not sulking
        if !isSulking {
            frustration -= 0.018 * dt
        }

        // Social need grows very gently when idle without interaction
        if currentState == .idle || currentState == .sleep {
            socialNeed += 0.004 * dt
        }

        clampAll()
    }

    public mutating func registerPositiveInteraction(happinessBoost: Double, stimulationBoost: Double = 0.08) {
        happiness = Self.clamp01(happiness + happinessBoost)
        stimulation = Self.clamp01(stimulation + stimulationBoost)
        socialNeed = Self.clamp01(socialNeed - happinessBoost * 1.4)
        // Petting or loving calms frustration immediately.
        frustration = Self.clamp01(frustration - 0.55)
    }

    public mutating func registerDisruption(frustrationDelta: Double, energyCost: Double = 0.02) {
        frustration = Self.clamp01(frustration + frustrationDelta)
        energy = Self.clamp01(energy - energyCost)
        stimulation = Self.clamp01(stimulation + 0.12)
    }

    public mutating func clampAll() {
        energy = Self.clamp01(energy)
        happiness = Self.clamp01(happiness)
        stimulation = Self.clamp01(stimulation)
        frustration = Self.clamp01(frustration)
        socialNeed = Self.clamp01(socialNeed)
        alertness = Self.clamp01(alertness)
    }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1.0, max(0.0, value))
    }
}
