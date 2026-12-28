import CoreGraphics
import Foundation

/// Strict 10-level priority order for Kitty's autonomous mood arbitration:
/// 1. Exam/Interview Shutdown
/// 2. Direct user interaction (can soothe angry sulk!)
/// 3. Angry sulk
/// 4. Alerts and reminders
/// 5. Focus timer
/// 6. File-holder reaction
/// 7. Apple Music
/// 8. Typing and mouse activity
/// 9. Energy and internal mood values
/// 10. Random ambient behavior
public enum IntentPriority: Int, Comparable, CaseIterable, Sendable {
    case randomAmbient = 10
    case personalityValues = 20
    case typingAndMouse = 30
    case appleMusic = 40
    case fileHolder = 50
    case focusTimer = 60
    case alertReminder = 70
    case angrySulk = 80
    case directUserInteraction = 90
    case examShutdown = 100

    public static let fileAndClipboard: IntentPriority = .fileHolder
    public static let safetyShutdown: IntentPriority = .examShutdown

    public static func < (lhs: IntentPriority, rhs: IntentPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum MovementTarget: Sendable, Equatable {
    case none
    case cursor
    case ambientPoint(CGPoint)
}

public enum AmbientBehaviorKind: String, CaseIterable, Sendable {
    case idle
    case walk
    case sleep
    case jump
    case chase
    case happy
    case stretch
    case groom
    case yawn
    case pawSparkle
    case chaseVirtualBall
    case lookAround
    case tailFlick
    case rollOnBack
    case playWithYarn

    public var petState: PetState {
        switch self {
        case .idle, .groom, .lookAround, .tailFlick, .yawn:
            return .idle
        case .walk:
            return .walk
        case .sleep:
            return .sleep
        case .jump:
            return .jump
        case .chase, .chaseVirtualBall:
            return .chase
        case .happy, .stretch, .pawSparkle, .rollOnBack, .playWithYarn:
            return .happy
        }
    }

    public var isDisruptive: Bool {
        switch self {
        case .walk, .jump, .chase, .chaseVirtualBall, .playWithYarn:
            return true
        case .idle, .sleep, .happy, .stretch, .groom, .yawn, .pawSparkle, .lookAround, .tailFlick, .rollOnBack:
            return false
        }
    }

    public var weight: Double {
        switch self {
        case .idle: return 26.0
        case .tailFlick, .lookAround: return 13.0
        case .groom, .stretch: return 11.0
        case .yawn: return 8.0
        case .sleep: return 10.0
        case .walk: return 8.0
        case .jump: return 6.0
        case .pawSparkle, .rollOnBack, .playWithYarn: return 4.0
        case .chase, .chaseVirtualBall: return 2.5
        case .happy: return 1.5
        }
    }

    public var minimumCooldown: TimeInterval {
        switch self {
        case .idle, .tailFlick, .lookAround: return 4.0
        case .groom, .stretch, .yawn: return 12.0
        case .walk: return 14.0
        case .sleep: return 25.0
        case .jump: return 16.0
        case .pawSparkle, .rollOnBack, .playWithYarn: return 20.0
        case .chase, .chaseVirtualBall: return 30.0
        case .happy: return 35.0
        }
    }

    public var defaultEffects: [EffectKind] {
        switch self {
        case .sleep: return [.zzz]
        case .walk: return [.dust]
        case .chase, .chaseVirtualBall: return [.dust, .speedLines]
        case .jump: return [.dust, .motionTrail]
        case .happy, .rollOnBack: return [.hearts, .sparkles]
        case .pawSparkle, .playWithYarn, .stretch: return [.sparkles]
        case .idle, .groom, .yawn, .lookAround, .tailFlick: return []
        }
    }
}

public enum BehaviorReason: String, Sendable, Equatable {
    case examSafetyShutdown
    case debugAnimationTest
    case sleepQuietly
    case userClick
    case userDragSulk
    case frustrationThresholdSulk
    case cursorPassPurr
    case returnFromLongIdle
    case followArrivedHappy
    case alertNotification
    case focusSession
    case focusBreak
    case focusCompleteAlert
    case focusCompleteHappy
    case fileAdded
    case fileDraggedOut
    case fileMissing
    case appleMusicPlaying
    case typingActivity
    case followCursor
    case lowEnergySleep
    case ambientRandom
}

public struct BehaviorIntent: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let state: PetState
    public let reason: BehaviorReason
    public let reasonDescription: String
    public let priority: IntentPriority
    public let duration: TimeInterval?
    public let canBeInterrupted: Bool
    public let cooldown: TimeInterval
    public let soundEffect: KittySoundEffect?
    public let movementTarget: MovementTarget
    public let effects: [EffectKind]
    public let ambientKind: AmbientBehaviorKind?
    public let createdAt: Date
    public let expiresAt: Date?

    public init(
        id: UUID = UUID(),
        state: PetState,
        reason: BehaviorReason,
        reasonDescription: String = "",
        priority: IntentPriority,
        duration: TimeInterval? = nil,
        canBeInterrupted: Bool = true,
        cooldown: TimeInterval = 0,
        soundEffect: KittySoundEffect? = nil,
        movementTarget: MovementTarget = .none,
        effects: [EffectKind] = [],
        ambientKind: AmbientBehaviorKind? = nil,
        createdAt: Date,
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.state = state
        self.reason = reason
        self.reasonDescription = reasonDescription.isEmpty ? reason.rawValue : reasonDescription
        self.priority = priority
        self.duration = duration
        self.canBeInterrupted = canBeInterrupted
        self.cooldown = cooldown
        self.soundEffect = soundEffect
        self.movementTarget = movementTarget
        self.effects = effects
        self.ambientKind = ambientKind
        self.createdAt = createdAt
        self.expiresAt = expiresAt ?? duration.map { createdAt.addingTimeInterval($0) }
    }

    public func isExpired(at date: Date) -> Bool {
        guard let expiresAt else { return false }
        return date >= expiresAt
    }
}

public enum PetReactionEvent: String, Sendable, Equatable {
    case purr
    case angrySulk
    case happyTap
    case soothedFromAnger
}
