import CoreGraphics
import Foundation
import Observation

public enum AnimationPhase: String, Sendable, Equatable {
    case entry
    case loop
    case exit
}

public typealias SpriteAnimator = AnimationController

/// Renders the state selected by `MoodDecisionEngine`, managing frame progression,
/// entry/loop/exit phases, missing-strip fallbacks, and layered particle effects.
@MainActor
@Observable
public final class AnimationController {
    public private(set) var skin: LoadedSkin
    public private(set) var state: PetState = .idle
    public private(set) var phase: AnimationPhase = .loop
    public private(set) var sleepPhase: SleepLifecyclePhase = .awake
    public private(set) var ambientKind: AmbientBehaviorKind?
    public private(set) var isSulking: Bool = false
    public private(set) var currentFrameIndex: Int = 0
    public private(set) var isRunning: Bool = false
    public private(set) var usedFallbackAnimation: Bool = false
    public private(set) var resolvedSourceState: PetState = .idle

    public var facingRight: Bool = true
    public var targetDisplaySize: Double
    public let effectSystem: EffectSystem

    @ObservationIgnored
    private var frameTimer: Timer?
    @ObservationIgnored
    private var phaseTimeRemaining: TimeInterval = 0
    @ObservationIgnored
    private var intentEffects: [EffectKind] = []

    public var currentResolution: SkinAnimationResolution {
        skin.resolvedAnimation(for: state)
    }

    public var currentAnimation: LoadedAnimation {
        currentResolution.animation
    }

    public var currentFrame: CGImage? {
        let frames = currentAnimation.frames
        guard !frames.isEmpty else { return nil }
        return frames[currentFrameIndex % frames.count]
    }

    public var currentHitMask: AlphaHitMask? {
        let masks = currentAnimation.hitMasks
        guard !masks.isEmpty else { return nil }
        return masks[currentFrameIndex % masks.count]
    }

    public var filter: SkinFilter {
        skin.manifest.filter
    }

    public var displaySize: CGSize {
        let maxSide = KittyPreferences.clampDisplaySize(targetDisplaySize)
        let fw = Double(max(1, skin.manifest.frameWidth))
        let fh = Double(max(1, skin.manifest.frameHeight))
        let aspect = fw / fh
        if fw >= fh {
            return CGSize(width: maxSide, height: (maxSide / aspect).rounded())
        } else {
            return CGSize(width: (maxSide * aspect).rounded(), height: maxSide)
        }
    }

    public init(
        skin: LoadedSkin,
        initialState: PetState = .idle,
        targetDisplaySize: Double = KittyPreferences.defaultPetDisplaySize,
        effectSystem: EffectSystem = EffectSystem()
    ) {
        self.skin = skin
        self.state = initialState
        self.targetDisplaySize = targetDisplaySize
        self.effectSystem = effectSystem
        applyResolvedAnimationAndEffects(resetFrame: true)
    }

    public func start() {
        stopFrameTimerOnly()
        isRunning = true
        scheduleTimer()
    }

    public func stop() {
        stopFrameTimerOnly()
        isRunning = false
        effectSystem.stopAllEffects()
    }

    public func applyDecision(
        state newState: PetState,
        effects: [EffectKind] = [],
        sleepPhase newSleepPhase: SleepLifecyclePhase = .awake,
        ambientKind newAmbientKind: AmbientBehaviorKind? = nil,
        isSulking newIsSulking: Bool = false
    ) {
        self.sleepPhase = newSleepPhase
        self.ambientKind = newAmbientKind
        self.isSulking = newIsSulking
        let stateChanged = (state != newState)
        let effectsChanged = (intentEffects != effects)
        guard stateChanged || effectsChanged else {
            // Do not reset to frame zero when the same state continues.
            return
        }

        if stateChanged {
            state = newState
            phase = .entry
            phaseTimeRemaining = 0.18
        }
        intentEffects = effects
        applyResolvedAnimationAndEffects(resetFrame: stateChanged)
    }

    public func setState(_ newState: PetState) {
        applyDecision(state: newState, effects: intentEffects)
    }

    public func beginExitPhase() {
        phase = .exit
        phaseTimeRemaining = 0.15
    }

    public func setSkin(_ newSkin: LoadedSkin) {
        skin = newSkin
        applyResolvedAnimationAndEffects(resetFrame: true)
        if isRunning {
            scheduleTimer()
        }
    }

    public func advanceFrame() {
        let count = currentAnimation.frames.count
        guard count > 1 else {
            currentFrameIndex = 0
            return
        }
        currentFrameIndex = (currentFrameIndex + 1) % count
    }

    public func stepEffects(deltaTime: TimeInterval) {
        if phase == .entry || phase == .exit {
            phaseTimeRemaining -= deltaTime
            if phaseTimeRemaining <= 0 {
                phase = .loop
            }
        }
        effectSystem.step(deltaTime: deltaTime)
    }

    private func applyResolvedAnimationAndEffects(resetFrame: Bool) {
        let resolution = skin.resolvedAnimation(for: state)
        usedFallbackAnimation = resolution.usedFallback
        resolvedSourceState = resolution.resolvedState

        if resetFrame {
            currentFrameIndex = 0
        } else if !resolution.animation.frames.isEmpty {
            currentFrameIndex = currentFrameIndex % resolution.animation.frames.count
        }

        var combinedKinds: [EffectKind] = []
        for kind in resolution.effects + intentEffects {
            if !combinedKinds.contains(kind) {
                combinedKinds.append(kind)
            }
        }

        let dir = facingRight ? 1.0 : -1.0
        let descriptors = combinedKinds.map { kind in
            EffectSystem.defaultDescriptor(
                for: kind,
                anchorNormalized: skin.normalizedAnchor(for: kind),
                direction: dir
            )
        }
        effectSystem.configure(effects: descriptors)
    }

    private func stopFrameTimerOnly() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    private func scheduleTimer() {
        stopFrameTimerOnly()
        let fps = max(0.5, min(120.0, skin.manifest.fps))
        let interval = 1.0 / fps
        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceFrame()
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        frameTimer = newTimer
    }
}
