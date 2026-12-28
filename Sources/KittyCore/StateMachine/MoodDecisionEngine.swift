import CoreGraphics
import Foundation

public struct MoodDecisionSnapshot: Sendable, Equatable {
    public let state: PetState
    public let activeIntent: BehaviorIntent?
    public let reasonDescription: String
    public let effects: [EffectKind]
    public let personality: CatPersonalityValues
    public let sleepPhase: SleepLifecyclePhase
    public let isAutonomousEnabled: Bool
    public let isBehaviorPaused: Bool
    public let isFollowModeEnabled: Bool
    public let isSleepQuietlyEnabled: Bool
    public let isFocusModeActive: Bool
    public let isSulking: Bool
    public let isSafetyShutdownActive: Bool
    public let shouldFaceAwayFromCursor: Bool
    public let currentAmbientKind: AmbientBehaviorKind?

    public init(
        state: PetState,
        activeIntent: BehaviorIntent?,
        reasonDescription: String,
        effects: [EffectKind],
        personality: CatPersonalityValues,
        sleepPhase: SleepLifecyclePhase,
        isAutonomousEnabled: Bool,
        isBehaviorPaused: Bool,
        isFollowModeEnabled: Bool,
        isSleepQuietlyEnabled: Bool,
        isFocusModeActive: Bool,
        isSulking: Bool,
        isSafetyShutdownActive: Bool,
        shouldFaceAwayFromCursor: Bool,
        currentAmbientKind: AmbientBehaviorKind?
    ) {
        self.state = state
        self.activeIntent = activeIntent
        self.reasonDescription = reasonDescription
        self.effects = effects
        self.personality = personality
        self.sleepPhase = sleepPhase
        self.isAutonomousEnabled = isAutonomousEnabled
        self.isBehaviorPaused = isBehaviorPaused
        self.isFollowModeEnabled = isFollowModeEnabled
        self.isSleepQuietlyEnabled = isSleepQuietlyEnabled
        self.isFocusModeActive = isFocusModeActive
        self.isSulking = isSulking
        self.isSafetyShutdownActive = isSafetyShutdownActive
        self.shouldFaceAwayFromCursor = shouldFaceAwayFromCursor
        self.currentAmbientKind = currentAmbientKind
    }
}

public typealias PetStateMachine = MoodDecisionEngine

/// Pure logic-based cat personality & behavior decision engine for Kitty.
/// Separates mood decisions and intent arbitration from rendering (`AnimationController`).
public final class MoodDecisionEngine {
    public static let followStartDistance: CGFloat = 92.0
    public static let followStopDistance: CGFloat = 64.0
    public static let followChaseDistanceThreshold: CGFloat = 260.0
    public static let followChaseCursorSpeedThreshold: CGFloat = 900.0
    public static let sulkDurationSeconds: TimeInterval = 30.0
    public static let happyPurrDurationSeconds: TimeInterval = 4.0
    public static let frustrationThreshold: Double = 0.75

    private let clock: any PetClock
    private var randomSource: any RandomSource
    public let activityMonitor: ActivityMonitor
    private let intentQueue = BehaviorIntentQueue()

    public private(set) var personality: CatPersonalityValues
    private var lastTickTime: Date
    private var lastAmbientKind: AmbientBehaviorKind?
    private var ambientCooldownUntil: [AmbientBehaviorKind: Date] = [:]
    private var nextAmbientDecisionAt: Date?
    private var pendingFocusHappyAt: Date?
    private var wasSulkingLastTick: Bool = false
    private var wasSleepingLastTick: Bool = false
    private var sleepEnteredAt: Date?
    private var wakeUntil: Date?
    private var lastAnnouncedIntentID: UUID?
    private var lastAmbientBurstTimestamps: [Date] = []

    public var isAutonomousEnabled: Bool = true {
        didSet {
            if !isAutonomousEnabled {
                intentQueue.removeAll { $0.priority == .randomAmbient || $0.priority == .personalityValues }
                nextAmbientDecisionAt = nil
            }
        }
    }

    public var isBehaviorPaused: Bool = false

    public var isFollowModeEnabled: Bool {
        didSet {
            if !isFollowModeEnabled {
                intentQueue.remove(reason: .followCursor)
            }
        }
    }

    public var isSleepQuietlyEnabled: Bool = false {
        didSet {
            let now = clock.now
            if isSleepQuietlyEnabled {
                sleepEnteredAt = now
                let intent = BehaviorIntent(
                    state: .sleep,
                    reason: .sleepQuietly,
                    reasonDescription: "sleep: sleeping quietly by user choice",
                    priority: .directUserInteraction,
                    canBeInterrupted: false,
                    movementTarget: .none,
                    effects: [.zzz],
                    createdAt: now,
                    expiresAt: nil
                )
                enqueueNonAmbient(intent, at: now)
            } else {
                intentQueue.remove(reason: .sleepQuietly)
            }
        }
    }

    public var isFocusModeActive: Bool {
        activityMonitor.focusPhase == .focusing || manualFocusSuppression
    }
    private var manualFocusSuppression: Bool = false

    public private(set) var isSafetyShutdownActive: Bool = false

    public var onReactionEvent: ((PetReactionEvent) -> Void)?
    public var onSoundRequested: ((KittySoundEffect) -> Void)?

    public init(
        clock: any PetClock = SystemPetClock(),
        randomSource: any RandomSource = SystemRandomSource(),
        initialPersonality: CatPersonalityValues = CatPersonalityValues(),
        isFollowModeEnabled: Bool = false,
        isAutonomousEnabled: Bool = true
    ) {
        self.clock = clock
        self.randomSource = randomSource
        self.personality = initialPersonality
        self.activityMonitor = ActivityMonitor(now: clock.now)
        self.lastTickTime = clock.now
        self.isFollowModeEnabled = isFollowModeEnabled
        self.isAutonomousEnabled = isAutonomousEnabled
        self.nextAmbientDecisionAt = clock.now.addingTimeInterval(2.5)
    }

    public var currentState: PetState {
        currentSnapshot.state
    }

    public var currentSnapshot: MoodDecisionSnapshot {
        let now = clock.now
        if isSafetyShutdownActive {
            let shutdownIntent = intentQueue.winningIntent(at: now)
            return MoodDecisionSnapshot(
                state: .idle,
                activeIntent: shutdownIntent,
                reasonDescription: "idle: exam/interview safety shutdown active",
                effects: [],
                personality: personality,
                sleepPhase: .awake,
                isAutonomousEnabled: isAutonomousEnabled,
                isBehaviorPaused: isBehaviorPaused,
                isFollowModeEnabled: isFollowModeEnabled,
                isSleepQuietlyEnabled: isSleepQuietlyEnabled,
                isFocusModeActive: isFocusModeActive,
                isSulking: false,
                isSafetyShutdownActive: true,
                shouldFaceAwayFromCursor: false,
                currentAmbientKind: nil
            )
        }

        let winner = intentQueue.winningIntent(at: now)
        let sulking = isCurrentlySulking(at: now)
        let state = winner?.state ?? .idle
        let reasonText = winner?.reasonDescription ?? "idle: calm default"
        let effects = winner?.effects ?? []
        let sleepPhase = resolveSleepPhase(state: state, at: now)

        return MoodDecisionSnapshot(
            state: state,
            activeIntent: winner,
            reasonDescription: reasonText,
            effects: effects,
            personality: personality,
            sleepPhase: sleepPhase,
            isAutonomousEnabled: isAutonomousEnabled,
            isBehaviorPaused: isBehaviorPaused,
            isFollowModeEnabled: isFollowModeEnabled,
            isSleepQuietlyEnabled: isSleepQuietlyEnabled,
            isFocusModeActive: isFocusModeActive,
            isSulking: sulking,
            isSafetyShutdownActive: false,
            shouldFaceAwayFromCursor: sulking,
            currentAmbientKind: winner?.ambientKind
        )
    }

    // MARK: - Main Tick

    @discardableResult
    public func tick(
        petCenter: CGPoint? = nil,
        cursorLocation: CGPoint? = nil
    ) -> MoodDecisionSnapshot {
        let now = clock.now
        let dt = max(0, now.timeIntervalSince(lastTickTime))
        lastTickTime = now

        guard !isSafetyShutdownActive else {
            return currentSnapshot
        }

        intentQueue.pruneExpired(at: now)

        // Update focus/activity category & personality time integration.
        let preState = intentQueue.winningIntent(at: now)?.state ?? .idle
        let currentlySulking = isCurrentlySulking(at: now)
        let isLongIdle = activityMonitor.isLongIdle(at: now)
        let isFocusWork = activityMonitor.focusPhase == .focusing && preState == .work
        personality.applyTimeStep(
            deltaTime: dt,
            currentState: preState,
            isLongIdle: isLongIdle,
            isFocusQuietWork: isFocusWork,
            isSulking: currentlySulking
        )
        syncActivityCategory(state: preState, sulking: currentlySulking)

        // Transition from focus-complete alert to celebratory happy.
        if let pendingAt = pendingFocusHappyAt,
           now >= pendingAt,
           !intentQueue.contains(reason: .focusCompleteAlert, at: now) {
            pendingFocusHappyAt = nil
            enqueueFocusCompleteHappy(at: now)
        }

        // Gradual sigh/stretch recovery when sulk ends.
        if wasSulkingLastTick && !currentlySulking {
            personality.frustration = max(0.0, personality.frustration - 0.35)
            nextAmbientDecisionAt = now.addingTimeInterval(3.5)
        }
        wasSulkingLastTick = currentlySulking

        if let cursorLocation {
            activityMonitor.sampleCursorLocation(cursorLocation, at: now)
        }

        if isBehaviorPaused {
            return currentSnapshot
        }

        // Music sleep override check: if energy is very low, pause dance eligibility until rested.
        if activityMonitor.isMusicPlaying && personality.energyTier == .veryLow {
            intentQueue.remove(reason: .appleMusicPlaying)
        } else if activityMonitor.isMusicPlaying && !intentQueue.contains(reason: .appleMusicPlaying, at: now) && personality.energyTier >= .medium {
            enqueueMusicDance(at: now)
        }

        if isFollowModeEnabled,
           let petCenter,
           let cursorLocation {
            updateFollowIntent(petCenter: petCenter, cursorLocation: cursorLocation, at: now)
        } else {
            intentQueue.remove(reason: .followCursor)
        }

        // Very low energy pushes personality sleep unless alert/user action/focus overrides.
        if isAutonomousEnabled && !currentlySulking {
            evaluateEnergySleepRule(at: now)
        }

        // Schedule random ambient behavior only when autonomous and free of higher-priority intents.
        if isAutonomousEnabled && !currentlySulking && intentQueue.winningIntent(at: now) == nil {
            if let scheduled = nextAmbientDecisionAt {
                if now >= scheduled {
                    scheduleRandomAmbientBehavior(at: now)
                }
            } else {
                let delay = isLongIdle ? 3.5 : randomSource.nextDouble(in: 2.0...5.0)
                nextAmbientDecisionAt = now.addingTimeInterval(delay)
            }
        }

        // Track sleep entry/exit timestamps for yawn -> sleep -> wake micro-phases before reading snapshot.
        let pendingState = intentQueue.winningIntent(at: now)?.state ?? .idle
        if pendingState == .sleep && !wasSleepingLastTick {
            sleepEnteredAt = now
        } else if pendingState != .sleep && wasSleepingLastTick {
            sleepEnteredAt = nil
            wakeUntil = now.addingTimeInterval(1.2)
        }
        wasSleepingLastTick = (pendingState == .sleep)

        let snapshot = currentSnapshot

        if let winner = snapshot.activeIntent, winner.id != lastAnnouncedIntentID {
            lastAnnouncedIntentID = winner.id
            if let sound = winner.soundEffect, !(isFocusModeActive && winner.priority == .randomAmbient) {
                onSoundRequested?(sound)
            }
        }
        return snapshot
    }

    private func evaluateEnergySleepRule(at now: Date) {
        let shouldSleep = personality.energyTier == .veryLow
            && !activityMonitor.isTypingActive(at: now)
            && activityMonitor.focusPhase != .focusing
            && !activityMonitor.isMusicPlaying
            && activityMonitor.idleDuration(at: now) >= 5.0

        if shouldSleep && !intentQueue.contains(reason: .lowEnergySleep, at: now) {
            let sleepIntent = BehaviorIntent(
                state: .sleep,
                reason: .lowEnergySleep,
                reasonDescription: "sleep: low energy and no activity",
                priority: .personalityValues,
                duration: 18.0,
                canBeInterrupted: true,
                effects: [.zzz],
                createdAt: now
            )
            intentQueue.enqueue(sleepIntent, at: now)
        } else if !shouldSleep && personality.energy >= 0.65 {
            intentQueue.remove(reason: .lowEnergySleep)
        }
    }

    private func updateFollowIntent(petCenter: CGPoint, cursorLocation: CGPoint, at now: Date) {
        let distance = hypot(cursorLocation.x - petCenter.x, cursorLocation.y - petCenter.y)
        let currentlyFollowing = intentQueue.contains(reason: .followCursor, at: now)

        if currentlyFollowing {
            if distance <= Self.followStopDistance {
                intentQueue.remove(reason: .followCursor)
                personality.registerPositiveInteraction(happinessBoost: 0.08, stimulationBoost: 0.03)
                let arrivedIntent = BehaviorIntent(
                    state: .happy,
                    reason: .followArrivedHappy,
                    reasonDescription: "happy: arrived beside cursor",
                    priority: .typingAndMouse,
                    duration: 1.4,
                    canBeInterrupted: true,
                    soundEffect: nil,
                    movementTarget: .none,
                    effects: [.sparkles],
                    createdAt: now
                )
                enqueueNonAmbient(arrivedIntent, at: now)
                return
            }
        }

        let shouldChase = (distance > Self.followChaseDistanceThreshold
            || activityMonitor.estimatedCursorSpeed > Self.followChaseCursorSpeedThreshold)
            && personality.energyTier != .low
            && personality.energyTier != .veryLow
        let targetState: PetState = shouldChase ? .chase : .walk
        let reasonText = shouldChase
            ? "chase: catching up to cursor"
            : "walk: following cursor"

        if currentlyFollowing {
            if let existing = intentQueue.allActiveIntents.first(where: { $0.reason == .followCursor }),
               existing.state != targetState {
                let updated = BehaviorIntent(
                    state: targetState,
                    reason: .followCursor,
                    reasonDescription: reasonText,
                    priority: .typingAndMouse,
                    canBeInterrupted: true,
                    soundEffect: nil,
                    movementTarget: .cursor,
                    effects: shouldChase ? [.dust, .speedLines, .toyMouse] : [.dust, .toyMouse],
                    createdAt: now,
                    expiresAt: nil
                )
                intentQueue.enqueue(updated, at: now)
            }
        } else if distance > Self.followStartDistance && personality.energyTier != .veryLow {
            let followIntent = BehaviorIntent(
                state: targetState,
                reason: .followCursor,
                reasonDescription: reasonText,
                priority: .typingAndMouse,
                canBeInterrupted: true,
                soundEffect: nil,
                movementTarget: .cursor,
                effects: shouldChase ? [.dust, .speedLines, .toyMouse] : [.dust, .toyMouse],
                createdAt: now,
                expiresAt: nil
            )
            intentQueue.enqueue(followIntent, at: now)
        }
    }

    // MARK: - Activity Signals

    public func recordTypingActivity() {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }
        wakeSleepIfNeeded(at: now, isDisruption: false)

        let wokeFromLongIdle = activityMonitor.markUserReturnedIfLongIdle(at: now)
        activityMonitor.recordTypingActivity(at: now)
        personality.focusContext = activityMonitor.focusPhase == .focusing ? .focusSession : .typing
        personality.stimulation = min(1.0, personality.stimulation + 0.06)

        let intent = BehaviorIntent(
            state: .work,
            reason: .typingActivity,
            reasonDescription: "work: typing detected",
            priority: .typingAndMouse,
            duration: ActivityMonitor.typingActivityWindow,
            canBeInterrupted: true,
            movementTarget: .none,
            effects: [],
            createdAt: now
        )
        enqueueNonAmbient(intent, at: now)

        if wokeFromLongIdle {
            enqueueGentleWakeIfUnblocked(at: now)
        }
    }

    public func updateCursorOverPet(_ isOverPet: Bool) {
        let now = clock.now
        guard !isSafetyShutdownActive, !isSleepQuietlyEnabled else { return }

        if isOverPet && activityMonitor.markUserReturnedIfLongIdle(at: now) {
            enqueueGentleWakeIfUnblocked(at: now)
        }

        if activityMonitor.recordCursorOverPet(isOverPet, at: now) {
            // Loving/petting via 3 cursor passes automatically calms angry sulk!
            let wasSulking = sootheIfSulking(at: now)
            personality.registerPositiveInteraction(happinessBoost: 0.22, stimulationBoost: 0.08)

            let happyIntent = BehaviorIntent(
                state: .happy,
                reason: .cursorPassPurr,
                reasonDescription: wasSulking
                    ? "happy: soothed by cursor love"
                    : "happy: cursor passed over Kitty three times",
                priority: .directUserInteraction,
                duration: Self.happyPurrDurationSeconds,
                canBeInterrupted: true,
                soundEffect: .purr,
                movementTarget: .none,
                effects: [.hearts, .purrWaves],
                createdAt: now
            )
            if enqueueNonAmbient(happyIntent, at: now) {
                onReactionEvent?(wasSulking ? .soothedFromAnger : .purr)
            }
        }
    }

    public func triggerUserClickReaction() {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }
        _ = activityMonitor.markUserReturnedIfLongIdle(at: now)

        if isSleepQuietlyEnabled {
            isSleepQuietlyEnabled = false
            wakeUntil = now.addingTimeInterval(1.2)
            personality.registerPositiveInteraction(happinessBoost: 0.14, stimulationBoost: 0.06)
            let wakeHappy = BehaviorIntent(
                state: .happy,
                reason: .userClick,
                reasonDescription: "happy: woken up by pat",
                priority: .directUserInteraction,
                duration: 2.0,
                canBeInterrupted: true,
                soundEffect: .meow,
                movementTarget: .none,
                effects: [.hearts, .sparkles],
                createdAt: now
            )
            enqueueNonAmbient(wakeHappy, at: now)
            onReactionEvent?(.happyTap)
            return
        }

        // Check if petting/patting should immediately soothe an active angry sulk!
        if sootheIfSulking(at: now) {
            personality.registerPositiveInteraction(happinessBoost: 0.25, stimulationBoost: 0.06)
            let calmHappy = BehaviorIntent(
                state: .happy,
                reason: .userClick,
                reasonDescription: "happy: soothed by pat/love",
                priority: .directUserInteraction,
                duration: 2.8,
                canBeInterrupted: true,
                soundEffect: .purr,
                movementTarget: .none,
                effects: [.hearts, .sparkles],
                createdAt: now
            )
            enqueueNonAmbient(calmHappy, at: now)
            onReactionEvent?(.soothedFromAnger)
            return
        }

        wakeSleepIfNeeded(at: now, isDisruption: true)

        // Rapid repetitive poking (>= 6 clicks in 3s) triggers frustration; normal petting increases happiness.
        if activityMonitor.recordClickForFrustration(at: now) {
            personality.registerDisruption(frustrationDelta: 0.85, energyCost: 0.04)
            if personality.frustration >= Self.frustrationThreshold {
                triggerAngrySulk(reason: .frustrationThresholdSulk, description: "angry: repeated rapid clicks", at: now)
                return
            }
        }

        personality.registerPositiveInteraction(happinessBoost: 0.14, stimulationBoost: 0.06)
        let useJump = personality.energyTier == .high && randomSource.nextInt(in: 0..<4) == 0
        let intent = BehaviorIntent(
            state: useJump ? .jump : .happy,
            reason: .userClick,
            reasonDescription: useJump ? "jump: playful pet bounce" : "happy: petted by user",
            priority: .directUserInteraction,
            duration: 2.4,
            canBeInterrupted: true,
            soundEffect: .meow,
            movementTarget: .none,
            effects: useJump ? [.dust, .motionTrail, .hearts] : [.hearts, .sparkles],
            createdAt: now
        )
        if enqueueNonAmbient(intent, at: now) {
            onReactionEvent?(.happyTap)
        }
    }

    public func recordDrag(
        from startPoint: CGPoint,
        to endPoint: CGPoint,
        referenceCursorPoint: CGPoint? = nil
    ) {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }
        _ = activityMonitor.markUserReturnedIfLongIdle(at: now)

        let dragDistance = hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y)
        if isSleepQuietlyEnabled {
            if dragDistance >= 12.0 {
                isSleepQuietlyEnabled = false
                wakeUntil = now.addingTimeInterval(1.2)
            } else {
                return
            }
        }

        let wasChasing = intentQueue.allActiveIntents.contains {
            $0.reason == .followCursor && $0.state == .chase && !$0.isExpired(at: now)
        }
        wakeSleepIfNeeded(at: now, isDisruption: true)

        guard dragDistance >= ActivityMonitor.largeDragDistanceThreshold else {
            return
        }
        if let ref = referenceCursorPoint {
            let endToRef = hypot(endPoint.x - ref.x, endPoint.y - ref.y)
            let startToRef = hypot(startPoint.x - ref.x, startPoint.y - ref.y)
            if endToRef > 8.0 && endToRef <= startToRef {
                return
            }
        }

        personality.registerDisruption(frustrationDelta: 0.28, energyCost: 0.03)
        if wasChasing && activityMonitor.recordChaseCancellation(at: now) {
            personality.registerDisruption(frustrationDelta: 0.30, energyCost: 0.02)
        }

        let threeDrags = activityMonitor.recordDrag(
            from: startPoint,
            to: endPoint,
            referenceCursorPoint: referenceCursorPoint,
            at: now
        )

        if threeDrags {
            triggerAngrySulk(
                reason: .userDragSulk,
                description: "angry: three disruptive drags within 60 seconds",
                at: now
            )
        } else if personality.frustration >= Self.frustrationThreshold {
            triggerAngrySulk(
                reason: .userDragSulk,
                description: "angry: frustration threshold reached",
                at: now
            )
        }
    }

    public func setMusicPlaying(_ isPlaying: Bool) {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }
        activityMonitor.setMusicPlaying(isPlaying, at: now)

        if isPlaying {
            if personality.energyTier >= .medium {
                enqueueMusicDance(at: now)
            }
        } else {
            intentQueue.remove(reason: .appleMusicPlaying)
        }
    }

    public func setFocusPhase(_ phase: FocusActivityPhase, manualFocusMode: Bool? = nil) {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }
        if let manualFocusMode {
            manualFocusSuppression = manualFocusMode
        }
        activityMonitor.setFocusPhase(phase, at: now)

        if isFocusModeActive {
            intentQueue.removeAll {
                $0.priority == .randomAmbient && ($0.ambientKind?.isDisruptive ?? false)
            }
        }

        switch phase {
        case .inactive:
            personality.focusContext = .none
            intentQueue.remove(reason: .focusSession)
            intentQueue.remove(reason: .focusBreak)
        case .focusing:
            personality.focusContext = .focusSession
            intentQueue.remove(reason: .focusBreak)
            let workIntent = BehaviorIntent(
                state: .work,
                reason: .focusSession,
                reasonDescription: "work: focus timer active",
                priority: .focusTimer,
                canBeInterrupted: true,
                movementTarget: .none,
                effects: [],
                createdAt: now,
                expiresAt: nil
            )
            enqueueNonAmbient(workIntent, at: now)
        case .onBreak:
            personality.focusContext = .focusBreak
            intentQueue.remove(reason: .focusSession)
            let breakOptions: [PetState] = [.happy, .jump]
            let chosen = breakOptions[randomSource.nextInt(in: 0..<breakOptions.count)]
            let breakIntent = BehaviorIntent(
                state: chosen,
                reason: .focusBreak,
                reasonDescription: "\(chosen.rawValue): focus break time",
                priority: .focusTimer,
                duration: 10.0,
                canBeInterrupted: true,
                soundEffect: .focusBreak,
                movementTarget: .none,
                effects: chosen == .jump ? [.dust, .motionTrail, .sparkles] : [.hearts, .sparkles],
                createdAt: now
            )
            enqueueNonAmbient(breakIntent, at: now)
        }
    }

    public func triggerFocusCompleted() {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }
        intentQueue.remove(reason: .focusSession)
        intentQueue.remove(reason: .focusBreak)
        activityMonitor.setFocusPhase(.inactive, at: now)
        personality.focusContext = .none
        personality.registerPositiveInteraction(happinessBoost: 0.20, stimulationBoost: 0.05)

        let alertDuration: TimeInterval = 2.0
        let alertIntent = BehaviorIntent(
            state: .alert,
            reason: .focusCompleteAlert,
            reasonDescription: "alert: focus timer completed",
            priority: .focusTimer,
            duration: alertDuration,
            canBeInterrupted: true,
            soundEffect: .alert,
            movementTarget: .none,
            effects: [.alertSymbol],
            createdAt: now
        )
        enqueueNonAmbient(alertIntent, at: now)
        pendingFocusHappyAt = now.addingTimeInterval(alertDuration)
    }

    public func triggerAlert(duration: TimeInterval = 5.0, description: String = "alert: reminder") {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }
        wakeSleepIfNeeded(at: now, isDisruption: false)
        personality.alertness = 1.0
        let alertIntent = BehaviorIntent(
            state: .alert,
            reason: .alertNotification,
            reasonDescription: description,
            priority: .alertReminder,
            duration: max(0.5, duration),
            canBeInterrupted: true,
            soundEffect: .alert,
            movementTarget: .none,
            effects: [.alertSymbol],
            createdAt: now
        )
        enqueueNonAmbient(alertIntent, at: now)
    }

    public func dismissAlert() {
        personality.alertness = 0.0
        intentQueue.remove(reason: .alertNotification)
    }

    public func reportFileHolderEvent(_ event: FileHolderActivityEvent) {
        let now = clock.now
        guard !isSafetyShutdownActive else { return }

        let intent: BehaviorIntent
        switch event {
        case .filesAdded:
            personality.registerPositiveInteraction(happinessBoost: 0.12, stimulationBoost: 0.04)
            intent = BehaviorIntent(
                state: .happy,
                reason: .fileAdded,
                reasonDescription: "happy: files added to Hold Tray",
                priority: .fileHolder,
                duration: 2.5,
                canBeInterrupted: true,
                soundEffect: .happy,
                effects: [.hearts, .sparkles],
                createdAt: now
            )
        case .fileDraggedOut:
            personality.registerPositiveInteraction(happinessBoost: 0.15, stimulationBoost: 0.04)
            intent = BehaviorIntent(
                state: .happy,
                reason: .fileDraggedOut,
                reasonDescription: "happy: held file delivered",
                priority: .fileHolder,
                duration: 2.5,
                canBeInterrupted: true,
                soundEffect: .happy,
                effects: [.sparkles],
                createdAt: now
            )
        case .fileMissing:
            personality.alertness = 0.8
            intent = BehaviorIntent(
                state: .alert,
                reason: .fileMissing,
                reasonDescription: "alert: held file is missing",
                priority: .fileHolder,
                duration: 3.0,
                canBeInterrupted: true,
                soundEffect: .alert,
                effects: [.alertSymbol, .sweatDrop],
                createdAt: now
            )
        }
        enqueueNonAmbient(intent, at: now)
    }

    public func triggerExamSafetyShutdown() {
        let now = clock.now
        isSafetyShutdownActive = true
        isFollowModeEnabled = false
        isSleepQuietlyEnabled = false
        pendingFocusHappyAt = nil
        sleepEnteredAt = nil
        wakeUntil = nil
        intentQueue.clearAll()
        let shutdownIntent = BehaviorIntent(
            state: .idle,
            reason: .examSafetyShutdown,
            reasonDescription: "idle: exam/interview shutdown",
            priority: .examShutdown,
            canBeInterrupted: false,
            effects: [],
            createdAt: now,
            expiresAt: nil
        )
        intentQueue.enqueue(shutdownIntent, at: now)
    }

    public func clearSafetyShutdownForTests() {
        isSafetyShutdownActive = false
        intentQueue.remove(reason: .examSafetyShutdown)
    }

    /// Debug-only animation tester override (never exposed in release UI).
    public func setDebugAnimationOverride(_ state: PetState?, duration: TimeInterval? = nil) {
        let now = clock.now
        intentQueue.remove(reason: .debugAnimationTest)
        guard let state, !isSafetyShutdownActive else { return }
        let effects: [EffectKind]
        switch state {
        case .idle, .work: effects = []
        case .walk: effects = [.dust]
        case .chase: effects = [.dust, .speedLines]
        case .jump: effects = [.dust, .motionTrail]
        case .sleep: effects = [.zzz]
        case .dance: effects = [.headphones, .musicNotes, .rhythmicBob]
        case .happy: effects = [.hearts, .sparkles]
        case .angry: effects = [.steam, .redOutline, .groundShake]
        case .alert: effects = [.alertSymbol]
        }
        let intent = BehaviorIntent(
            state: state,
            reason: .debugAnimationTest,
            reasonDescription: "\(state.rawValue): debug animation test",
            priority: .directUserInteraction,
            duration: duration,
            canBeInterrupted: true,
            effects: effects,
            createdAt: now
        )
        enqueueNonAmbient(intent, at: now)
    }

    public func pushIntent(_ intent: BehaviorIntent) {
        guard !isSafetyShutdownActive else { return }
        intentQueue.enqueue(intent, at: clock.now)
    }

    public func triggerRandomAmbientBehaviorNow() {
        let now = clock.now
        guard !isSafetyShutdownActive, isAutonomousEnabled, !isBehaviorPaused else { return }
        intentQueue.pruneExpired(at: now)
        scheduleRandomAmbientBehavior(at: now)
    }

    // MARK: - Helpers

    private func isCurrentlySulking(at now: Date) -> Bool {
        intentQueue.contains(reason: .userDragSulk, at: now)
            || intentQueue.contains(reason: .frustrationThresholdSulk, at: now)
    }

    @discardableResult
    private func sootheIfSulking(at now: Date) -> Bool {
        let sulking = isCurrentlySulking(at: now)
        if sulking {
            intentQueue.remove(reason: .userDragSulk)
            intentQueue.remove(reason: .frustrationThresholdSulk)
            wasSulkingLastTick = false
        }
        return sulking
    }

    private func triggerAngrySulk(reason: BehaviorReason, description: String, at now: Date) {
        intentQueue.remove(reason: .userClick)
        intentQueue.remove(reason: .cursorPassPurr)
        personality.frustration = max(personality.frustration, 0.90)
        let sulkIntent = BehaviorIntent(
            state: .angry,
            reason: reason,
            reasonDescription: description,
            priority: .angrySulk,
            duration: Self.sulkDurationSeconds,
            canBeInterrupted: false,
            soundEffect: .angry,
            movementTarget: .none,
            effects: [.steam, .redOutline, .groundShake, .rainCloud],
            createdAt: now
        )
        enqueueNonAmbient(sulkIntent, at: now)
        wasSulkingLastTick = true
        onReactionEvent?(.angrySulk)
    }

    private func wakeSleepIfNeeded(at now: Date, isDisruption: Bool) {
        let active = intentQueue.winningIntent(at: now)
        guard active?.state == .sleep else { return }
        if active?.reason == .ambientRandom || active?.reason == .lowEnergySleep {
            intentQueue.remove(reason: .ambientRandom)
            intentQueue.remove(reason: .lowEnergySleep)
            wakeUntil = now.addingTimeInterval(1.2)
            if isDisruption && activityMonitor.recordSleepInterruption(at: now) {
                personality.registerDisruption(frustrationDelta: 0.40, energyCost: 0.04)
            }
        }
    }

    private func enqueueMusicDance(at now: Date) {
        let danceIntent = BehaviorIntent(
            state: .dance,
            reason: .appleMusicPlaying,
            reasonDescription: "dance: Apple Music is playing",
            priority: .appleMusic,
            canBeInterrupted: true,
            movementTarget: .none,
            effects: [.headphones, .musicNotes, .rhythmicBob],
            createdAt: now,
            expiresAt: nil
        )
        enqueueNonAmbient(danceIntent, at: now)
    }

    private func resolveSleepPhase(state: PetState, at now: Date) -> SleepLifecyclePhase {
        if state == .sleep {
            guard let entered = sleepEnteredAt else { return .sleeping }
            let elapsed = now.timeIntervalSince(entered)
            if elapsed < 0.7 { return .yawning }
            if elapsed < 1.3 { return .settling }
            return .sleeping
        }
        if let wakeUntil, now < wakeUntil {
            return .waking
        }
        return .awake
    }

    private func syncActivityCategory(state: PetState, sulking: Bool) {
        if sulking {
            personality.currentActivity = .sulking
        } else if state == .sleep {
            personality.currentActivity = .sleeping
        } else if state == .alert {
            personality.currentActivity = .alert
        } else if state == .dance {
            personality.currentActivity = .music
        } else if state == .work {
            personality.currentActivity = activityMonitor.focusPhase == .focusing ? .focus : .typing
        } else if state == .walk || state == .chase {
            personality.currentActivity = .moving
        } else {
            personality.currentActivity = .idle
        }
    }

    @discardableResult
    private func enqueueNonAmbient(_ intent: BehaviorIntent, at now: Date) -> Bool {
        let accepted = intentQueue.enqueue(intent, at: now)
        if accepted {
            deferAmbientDecision(after: intent.expiresAt ?? now)
        }
        return accepted
    }

    private func deferAmbientDecision(after date: Date) {
        let target = date.addingTimeInterval(2.5)
        if let existing = nextAmbientDecisionAt {
            nextAmbientDecisionAt = max(existing, target)
        } else {
            nextAmbientDecisionAt = target
        }
    }

    private func enqueueGentleWakeIfUnblocked(at now: Date) {
        personality.registerPositiveInteraction(happinessBoost: 0.08, stimulationBoost: 0.04)
        let wakeIntent = BehaviorIntent(
            state: .happy,
            reason: .returnFromLongIdle,
            reasonDescription: "happy: woke gently on return",
            priority: .typingAndMouse,
            duration: 2.0,
            canBeInterrupted: true,
            effects: [.sparkles],
            createdAt: now
        )
        enqueueNonAmbient(wakeIntent, at: now)
    }

    private func enqueueFocusCompleteHappy(at now: Date) {
        let happyIntent = BehaviorIntent(
            state: .happy,
            reason: .focusCompleteHappy,
            reasonDescription: "happy: focus timer celebration",
            priority: .focusTimer,
            duration: 3.5,
            canBeInterrupted: true,
            soundEffect: .happy,
            effects: [.hearts, .sparkles],
            createdAt: now
        )
        enqueueNonAmbient(happyIntent, at: now)
    }

    private func scheduleRandomAmbientBehavior(at now: Date) {
        // Track rapid ambient bursts (gradually lowers energy)
        lastAmbientBurstTimestamps.removeAll { now.timeIntervalSince($0) > 60.0 }
        lastAmbientBurstTimestamps.append(now)
        if lastAmbientBurstTimestamps.count >= 5 {
            personality.energy = max(0.0, personality.energy - 0.03)
        }

        let longIdle = activityMonitor.isLongIdle(at: now)
        let pool = eligibleAmbientPool(longIdle: longIdle)

        let eligible = pool.filter { kind in
            if kind == lastAmbientKind && pool.count > 1 {
                return false
            }
            if let until = ambientCooldownUntil[kind], now < until {
                return false
            }
            return true
        }

        let candidates: [AmbientBehaviorKind]
        if !eligible.isEmpty {
            candidates = eligible
        } else {
            let noRepeat = pool.filter { $0 != lastAmbientKind }
            candidates = noRepeat.isEmpty ? pool : noRepeat
        }

        let chosen = pickWeighted(from: candidates)
        lastAmbientKind = chosen

        let duration = ambientDuration(for: chosen)
        let expiresAt = now.addingTimeInterval(duration)
        ambientCooldownUntil[chosen] = expiresAt.addingTimeInterval(chosen.minimumCooldown)

        if chosen == .happy || chosen == .playWithYarn || chosen == .rollOnBack || chosen == .pawSparkle {
            personality.registerPositiveInteraction(happinessBoost: 0.05, stimulationBoost: 0.02)
        }

        let movementTarget: MovementTarget = (chosen == .walk || chosen == .chase || chosen == .chaseVirtualBall)
            ? .ambientPoint(.zero)
            : .none

        let intent = BehaviorIntent(
            state: chosen.petState,
            reason: .ambientRandom,
            reasonDescription: "\(chosen.petState.rawValue): ambient \(chosen.rawValue)",
            priority: .randomAmbient,
            duration: duration,
            canBeInterrupted: true,
            cooldown: chosen.minimumCooldown,
            movementTarget: movementTarget,
            effects: chosen.defaultEffects,
            ambientKind: chosen,
            createdAt: now,
            expiresAt: expiresAt
        )
        intentQueue.enqueue(intent, at: now)

        let cooldownGap = randomSource.nextDouble(in: 2.0...5.0)
        nextAmbientDecisionAt = expiresAt.addingTimeInterval(cooldownGap)
    }

    private func eligibleAmbientPool(longIdle: Bool) -> [AmbientBehaviorKind] {
        if isFocusModeActive {
            return [.idle, .sleep, .stretch, .groom, .tailFlick]
        }
        if longIdle {
            return [.sleep, .stretch, .groom, .yawn, .idle]
        }
        if personality.stimulation >= 0.70 {
            return [.idle, .lookAround, .tailFlick, .groom]
        }

        switch personality.energyTier {
        case .veryLow, .low:
            return [.yawn, .stretch, .sleep, .idle]
        case .medium:
            return [.idle, .stretch, .groom, .walk, .tailFlick, .lookAround]
        case .high:
            if personality.happiness >= 0.75 {
                return [.walk, .chaseVirtualBall, .jump, .groom, .playWithYarn, .rollOnBack, .happy, .pawSparkle, .idle]
            }
            return [.walk, .chase, .chaseVirtualBall, .jump, .groom, .stretch, .tailFlick, .lookAround, .idle]
        }
    }

    private func pickWeighted(from candidates: [AmbientBehaviorKind]) -> AmbientBehaviorKind {
        let totalWeight = candidates.reduce(0.0) { $0 + $1.weight }
        guard totalWeight > 0 else {
            return candidates[0]
        }
        let roll = randomSource.nextDouble(in: 0.0...totalWeight)
        var cumulative = 0.0
        for kind in candidates {
            cumulative += kind.weight
            if roll <= cumulative {
                return kind
            }
        }
        return candidates[candidates.count - 1]
    }

    private func ambientDuration(for kind: AmbientBehaviorKind) -> TimeInterval {
        switch kind {
        case .sleep:
            return randomSource.nextDouble(in: 10.0...16.0)
        case .chase, .chaseVirtualBall:
            return randomSource.nextDouble(in: 3.0...5.5)
        case .jump:
            return randomSource.nextDouble(in: 1.6...2.6)
        case .stretch, .groom, .yawn, .rollOnBack, .playWithYarn, .pawSparkle:
            return randomSource.nextDouble(in: 2.5...4.5)
        case .walk:
            return randomSource.nextDouble(in: 3.5...6.5)
        case .idle, .tailFlick, .lookAround:
            return randomSource.nextDouble(in: 3.5...6.5)
        case .happy:
            return randomSource.nextDouble(in: 2.5...3.5)
        }
    }
}
