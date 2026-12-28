import CoreGraphics
import Foundation
import Observation

public enum EffectKind: String, CaseIterable, Codable, Sendable {
    case dust
    case speedLines
    case hearts
    case sparkles
    case zzz
    case steam
    case alertSymbol
    case musicNotes
    case purrWaves
    case groundShake
    case motionTrail
    case sweatDrop
    case rainCloud
    // Layered mood overlays (used directly or as fallbacks when a skin strip is missing)
    case redOutline
    case closedEyes
    case headphones
    case rhythmicBob
    case toyMouse
}

public struct EffectColor: Sendable, Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let heartPink = EffectColor(red: 0.94, green: 0.35, blue: 0.48)
    public static let sparkleGold = EffectColor(red: 0.98, green: 0.82, blue: 0.32)
    public static let zzzBlue = EffectColor(red: 0.52, green: 0.68, blue: 0.92)
    public static let steamWhite = EffectColor(red: 0.96, green: 0.96, blue: 0.98)
    public static let alertAmber = EffectColor(red: 0.98, green: 0.72, blue: 0.18)
    public static let musicCyan = EffectColor(red: 0.36, green: 0.76, blue: 0.94)
    public static let dustTan = EffectColor(red: 0.84, green: 0.79, blue: 0.72)
    public static let angryRed = EffectColor(red: 0.92, green: 0.24, blue: 0.26)
    public static let sweatBlue = EffectColor(red: 0.45, green: 0.78, blue: 0.98)
    public static let rainSlate = EffectColor(red: 0.54, green: 0.62, blue: 0.74)
}

public struct EffectDescriptor: Sendable, Equatable {
    public let kind: EffectKind
    public let anchorNormalized: CGPoint
    public let scale: Double
    public let frameRate: Double
    public let duration: TimeInterval?
    public let opacity: Double
    public let direction: Double
    public let colorTint: EffectColor
    public let loops: Bool
    public let followsKitty: Bool

    public init(
        kind: EffectKind,
        anchorNormalized: CGPoint,
        scale: Double = 1.0,
        frameRate: Double = 6.0,
        duration: TimeInterval? = nil,
        opacity: Double = 1.0,
        direction: Double = 1.0,
        colorTint: EffectColor = .sparkleGold,
        loops: Bool = true,
        followsKitty: Bool = true
    ) {
        self.kind = kind
        self.anchorNormalized = anchorNormalized
        self.scale = scale
        self.frameRate = frameRate
        self.duration = duration
        self.opacity = opacity
        self.direction = direction
        self.colorTint = colorTint
        self.loops = loops
        self.followsKitty = followsKitty
    }
}

public struct EffectParticle: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let kind: EffectKind
    /// Normalized position inside Kitty's frame (x: 0...1 left-to-right, y: 0...1 top-to-bottom).
    public var normalizedPosition: CGPoint
    public var velocity: CGPoint
    public var age: TimeInterval
    public let lifetime: TimeInterval
    public var scale: Double
    public var opacity: Double
    public let colorTint: EffectColor
    public let followsKitty: Bool
    public let glyphIndex: Int

    public var progress: Double {
        guard lifetime > 0 else { return 1.0 }
        return min(1.0, max(0.0, age / lifetime))
    }

    public var isExpired: Bool {
        age >= lifetime
    }
}

@MainActor
@Observable
public final class EffectSystem {
    public private(set) var activeDescriptors: [EffectDescriptor] = []
    public private(set) var particles: [EffectParticle] = []
    public private(set) var elapsedTime: TimeInterval = 0
    public private(set) var shakeOffset: CGPoint = .zero
    public private(set) var hasRedOutline: Bool = false
    public private(set) var hasClosedEyesOverlay: Bool = false
    public private(set) var hasHeadphonesOverlay: Bool = false
    public private(set) var hasRhythmicBob: Bool = false
    public private(set) var hasToyMouseOverlay: Bool = false

    @ObservationIgnored
    private var spawnAccumulators: [EffectKind: TimeInterval] = [:]
    @ObservationIgnored
    private var glyphCounter: Int = 0

    public init() {}

    public func configure(effects: [EffectDescriptor]) {
        activeDescriptors = effects
        hasRedOutline = effects.contains { $0.kind == .redOutline }
        hasClosedEyesOverlay = effects.contains { $0.kind == .closedEyes }
        hasHeadphonesOverlay = effects.contains { $0.kind == .headphones }
        hasRhythmicBob = effects.contains { $0.kind == .rhythmicBob }
        hasToyMouseOverlay = effects.contains { $0.kind == .toyMouse }

        let activeKinds = Set(effects.map(\.kind))
        particles.removeAll { !activeKinds.contains($0.kind) }
        spawnAccumulators = spawnAccumulators.filter { activeKinds.contains($0.key) }

        // Spawn an immediate first particle for instant visual feedback.
        for descriptor in effects where isParticleEffect(descriptor.kind) {
            if !particles.contains(where: { $0.kind == descriptor.kind }) {
                spawnParticle(for: descriptor)
            }
        }
    }

    public func emitOneShot(_ descriptor: EffectDescriptor) {
        guard isParticleEffect(descriptor.kind) else { return }
        spawnParticle(for: descriptor)
    }

    public func step(deltaTime: TimeInterval) {
        guard deltaTime > 0 else { return }
        let dt = min(0.1, deltaTime)
        elapsedTime += dt

        // Update existing particles.
        for i in particles.indices {
            particles[i].age += dt
            particles[i].normalizedPosition.x += particles[i].velocity.x * dt
            particles[i].normalizedPosition.y += particles[i].velocity.y * dt
            let p = particles[i].progress
            // Smooth fade in and gentle fade out (no strobing).
            let fadeIn = min(1.0, p / 0.15)
            let fadeOut = p > 0.65 ? max(0.0, 1.0 - (p - 0.65) / 0.35) : 1.0
            particles[i].opacity = fadeIn * fadeOut
        }
        particles.removeAll { $0.isExpired }

        // Spawn continuous effects.
        for descriptor in activeDescriptors where descriptor.loops && isParticleEffect(descriptor.kind) {
            let interval = max(0.12, 1.0 / max(0.5, descriptor.frameRate * 0.45))
            let current = (spawnAccumulators[descriptor.kind] ?? 0) + dt
            if current >= interval {
                spawnAccumulators[descriptor.kind] = 0
                if particles.filter({ $0.kind == descriptor.kind }).count < 5 {
                    spawnParticle(for: descriptor)
                }
            } else {
                spawnAccumulators[descriptor.kind] = current
            }
        }

        // Gentle ground shake for angry stomp (subtle, damped).
        if activeDescriptors.contains(where: { $0.kind == .groundShake }) {
            let amp = 1.6
            shakeOffset = CGPoint(
                x: sin(elapsedTime * 28.0) * amp,
                y: cos(elapsedTime * 22.0) * (amp * 0.5)
            )
        } else {
            shakeOffset = .zero
        }
    }

    public func stopAllEffects() {
        activeDescriptors.removeAll()
        particles.removeAll()
        spawnAccumulators.removeAll()
        shakeOffset = .zero
        hasRedOutline = false
        hasClosedEyesOverlay = false
        hasHeadphonesOverlay = false
        hasRhythmicBob = false
        hasToyMouseOverlay = false
    }

    public nonisolated static func defaultAnchor(for kind: EffectKind) -> CGPoint {
        switch kind {
        case .dust: return CGPoint(x: 0.22, y: 0.86)
        case .speedLines: return CGPoint(x: 0.14, y: 0.52)
        case .hearts: return CGPoint(x: 0.72, y: 0.20)
        case .sparkles: return CGPoint(x: 0.50, y: 0.16)
        case .zzz: return CGPoint(x: 0.74, y: 0.20)
        case .steam: return CGPoint(x: 0.50, y: 0.14)
        case .alertSymbol: return CGPoint(x: 0.50, y: 0.10)
        case .musicNotes: return CGPoint(x: 0.78, y: 0.18)
        case .purrWaves: return CGPoint(x: 0.50, y: 0.35)
        case .groundShake: return CGPoint(x: 0.50, y: 0.90)
        case .motionTrail: return CGPoint(x: 0.28, y: 0.60)
        case .sweatDrop: return CGPoint(x: 0.76, y: 0.28)
        case .rainCloud: return CGPoint(x: 0.50, y: 0.08)
        case .redOutline, .closedEyes, .headphones, .rhythmicBob:
            return CGPoint(x: 0.50, y: 0.50)
        case .toyMouse:
            return CGPoint(x: 0.88, y: 0.84)
        }
    }

    public nonisolated static func defaultDescriptor(
        for kind: EffectKind,
        anchorNormalized: CGPoint? = nil,
        direction: Double = 1.0
    ) -> EffectDescriptor {
        let anchor = anchorNormalized ?? defaultAnchor(for: kind)
        switch kind {
        case .dust:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 8, colorTint: .dustTan, followsKitty: false)
        case .speedLines:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 10, direction: direction, colorTint: .steamWhite)
        case .hearts:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 5, colorTint: .heartPink)
        case .sparkles:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 6, colorTint: .sparkleGold)
        case .zzz:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 3.5, colorTint: .zzzBlue)
        case .steam:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 6, colorTint: .steamWhite)
        case .alertSymbol:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 4, colorTint: .alertAmber)
        case .musicNotes:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 4.5, colorTint: .musicCyan)
        case .purrWaves:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 4, colorTint: .heartPink)
        case .groundShake:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 12, colorTint: .angryRed)
        case .motionTrail:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 8, colorTint: .dustTan, followsKitty: false)
        case .sweatDrop:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 4, colorTint: .sweatBlue)
        case .rainCloud:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, frameRate: 4, colorTint: .rainSlate)
        case .redOutline:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor, opacity: 0.65, colorTint: .angryRed)
        case .closedEyes, .headphones, .rhythmicBob, .toyMouse:
            return EffectDescriptor(kind: kind, anchorNormalized: anchor)
        }
    }

    private func isParticleEffect(_ kind: EffectKind) -> Bool {
        switch kind {
        case .redOutline, .closedEyes, .headphones, .rhythmicBob, .groundShake, .toyMouse:
            return false
        default:
            return true
        }
    }

    private func spawnParticle(for descriptor: EffectDescriptor) {
        glyphCounter = (glyphCounter + 1) % 3
        let idx = glyphCounter
        let driftSign = (idx % 2 == 0) ? 1.0 : -1.0

        let velocity: CGPoint
        let lifetime: TimeInterval
        var startPos = descriptor.anchorNormalized

        switch descriptor.kind {
        case .zzz:
            velocity = CGPoint(x: 0.05, y: -0.14)
            lifetime = 1.6
        case .hearts:
            startPos.x += driftSign * 0.07
            velocity = CGPoint(x: driftSign * 0.05, y: -0.16)
            lifetime = 1.25
        case .sparkles:
            startPos.x += driftSign * 0.16
            startPos.y += Double(idx) * 0.04
            velocity = CGPoint(x: 0, y: -0.05)
            lifetime = 0.9
        case .steam:
            startPos.x = idx == 0 ? 0.28 : 0.72
            velocity = CGPoint(x: (idx == 0 ? -0.04 : 0.04), y: -0.18)
            lifetime = 0.85
        case .dust:
            velocity = CGPoint(x: -descriptor.direction * 0.14, y: -0.04)
            lifetime = 0.55
        case .speedLines:
            startPos.y += Double(idx - 1) * 0.10
            velocity = CGPoint(x: -descriptor.direction * 0.25, y: 0)
            lifetime = 0.40
        case .musicNotes:
            startPos.x = idx % 2 == 0 ? 0.82 : 0.18
            velocity = CGPoint(x: driftSign * 0.04, y: -0.15)
            lifetime = 1.3
        case .alertSymbol:
            velocity = CGPoint(x: 0, y: -0.04)
            lifetime = 1.0
        case .purrWaves:
            velocity = CGPoint(x: 0, y: -0.03)
            lifetime = 1.1
        case .motionTrail:
            velocity = CGPoint(x: 0, y: 0.05)
            lifetime = 0.45
        case .sweatDrop:
            velocity = CGPoint(x: 0.02, y: 0.12)
            lifetime = 0.9
        case .rainCloud:
            velocity = CGPoint(x: 0, y: 0.02)
            lifetime = 1.2
        default:
            velocity = .zero
            lifetime = 0.8
        }

        let particle = EffectParticle(
            id: UUID(),
            kind: descriptor.kind,
            normalizedPosition: startPos,
            velocity: velocity,
            age: 0,
            lifetime: lifetime,
            scale: descriptor.scale,
            opacity: 1.0,
            colorTint: descriptor.colorTint,
            followsKitty: descriptor.followsKitty,
            glyphIndex: idx
        )
        particles.append(particle)
    }
}
