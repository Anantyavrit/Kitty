import SwiftUI

public struct PetView: View {
    private let animator: AnimationController

    public init(animator: AnimationController) {
        self.animator = animator
    }

    public var body: some View {
        let size = animator.displaySize
        let effects = animator.effectSystem

        ZStack {
            // Base sprite layer + mood overlays + continuous 30Hz micro-expressions
            baseSpriteLayer(size: size, effects: effects)

            if effects.hasToyMouseOverlay {
                ToyMouseOverlay(
                    size: size,
                    facingRight: animator.facingRight,
                    t: effects.elapsedTime
                )
                .allowsHitTesting(false)
            }

            // Reusable particle effects layer
            particleLayer(size: size, effects: effects)
                .allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height)
        .background(Color.clear)
    }

    @ViewBuilder
    private func baseSpriteLayer(size: CGSize, effects: EffectSystem) -> some View {
        let micro = microTransform(
            state: animator.state,
            phase: animator.phase,
            sleepPhase: animator.sleepPhase,
            ambientKind: animator.ambientKind,
            isSulking: animator.isSulking,
            rhythmicBob: effects.hasRhythmicBob,
            t: effects.elapsedTime
        )
        let alertPulse = animator.state == .alert
            ? (0.35 + 0.35 * (0.5 + 0.5 * sin(effects.elapsedTime * 5.0)))
            : 0.0

        ZStack {
            if let frame = animator.currentFrame {
                Image(decorative: frame, scale: 1.0, orientation: .up)
                    .interpolation(animator.filter == .nearest ? .none : .medium)
                    .resizable()
                    .frame(width: size.width, height: size.height)
                    .colorMultiply(effects.hasRedOutline ? Color(red: 1.0, green: 0.78, blue: 0.78) : .white)
                    .shadow(
                        color: effects.hasRedOutline
                            ? Color.red.opacity(0.65)
                            : (animator.state == .alert ? Color.orange.opacity(alertPulse) : .clear),
                        radius: effects.hasRedOutline ? 2.8 : (animator.state == .alert ? 2.6 : 0)
                    )
            } else {
                Color.clear
                    .frame(width: size.width, height: size.height)
            }

            if effects.hasClosedEyesOverlay {
                ClosedEyesOverlay(size: size)
            }
            if effects.hasHeadphonesOverlay {
                HeadphonesOverlay(size: size)
            }
        }
        .scaleEffect(x: (animator.facingRight ? 1 : -1) * micro.scaleX, y: micro.scaleY, anchor: .bottom)
        .rotationEffect(.degrees(micro.angleDeg))
        .offset(x: effects.shakeOffset.x + micro.offsetX, y: effects.shakeOffset.y + micro.offsetY)
    }

    @ViewBuilder
    private func particleLayer(size: CGSize, effects: EffectSystem) -> some View {
        ZStack {
            ForEach(effects.particles) { particle in
                ParticleGlyphView(particle: particle, frameSize: size)
                    .position(
                        x: particle.normalizedPosition.x * size.width,
                        y: particle.normalizedPosition.y * size.height
                    )
                    .opacity(particle.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private struct MicroTransform {
        let scaleX: Double
        let scaleY: Double
        let offsetX: Double
        let offsetY: Double
        let angleDeg: Double
    }

    private func microTransform(
        state: PetState,
        phase: AnimationPhase,
        sleepPhase: SleepLifecyclePhase,
        ambientKind: AmbientBehaviorKind?,
        isSulking: Bool,
        rhythmicBob: Bool,
        t: TimeInterval
    ) -> MicroTransform {
        if phase == .entry {
            switch state {
            case .jump:
                return MicroTransform(scaleX: 1.12, scaleY: 0.85, offsetX: 0, offsetY: 2.5, angleDeg: 0)
            case .alert:
                return MicroTransform(scaleX: 0.94, scaleY: 1.08, offsetX: 0, offsetY: -4.5, angleDeg: 0)
            case .angry:
                return MicroTransform(scaleX: 1.08, scaleY: 0.94, offsetX: 0, offsetY: 2.0, angleDeg: -3.0)
            default:
                return MicroTransform(scaleX: 1.05, scaleY: 0.95, offsetX: 0, offsetY: 1.0, angleDeg: 0)
            }
        }
        if phase == .exit {
            return MicroTransform(scaleX: 0.97, scaleY: 1.03, offsetX: 0, offsetY: -1.0, angleDeg: 0)
        }

        if sleepPhase == .waking && state != .sleep {
            let stretch = 0.045 * sin(t * 6.0)
            return MicroTransform(
                scaleX: 0.97,
                scaleY: 1.05 + stretch,
                offsetX: 0,
                offsetY: -2.0,
                angleDeg: sin(t * 15.0) * 2.0
            )
        }

        switch state {
        case .idle:
            switch ambientKind {
            case .yawn:
                let yawnCurve = 0.5 + 0.5 * sin(t * 2.6)
                return MicroTransform(
                    scaleX: 1.0 - yawnCurve * 0.05,
                    scaleY: 1.0 + yawnCurve * 0.07,
                    offsetX: 0,
                    offsetY: -yawnCurve * 2.5,
                    angleDeg: -yawnCurve * 2.2
                )
            case .lookAround:
                let look = sin(t * 2.2)
                return MicroTransform(
                    scaleX: 1.0,
                    scaleY: 1.01,
                    offsetX: look * 2.0,
                    offsetY: 0,
                    angleDeg: look * 4.5
                )
            case .groom:
                let nod = abs(sin(t * 6.0))
                return MicroTransform(
                    scaleX: 1.0 + nod * 0.02,
                    scaleY: 0.98 - nod * 0.02,
                    offsetX: 0,
                    offsetY: nod * 2.2,
                    angleDeg: 3.0 + nod * 2.5
                )
            case .tailFlick:
                let flick = pow(max(0.0, sin(t * 3.0)), 10.0)
                return MicroTransform(
                    scaleX: 1.0,
                    scaleY: 1.01,
                    offsetX: 0,
                    offsetY: -flick * 1.2,
                    angleDeg: flick * 3.2
                )
            default:
                let breath = sin(t * 2.2) * 0.018
                let sway = sin(t * 1.1) * 0.9
                let earTwitch = pow(max(0.0, sin(t * 0.9)), 24.0) * 1.2
                return MicroTransform(
                    scaleX: 1.0 - breath * 0.6,
                    scaleY: 1.0 + breath,
                    offsetX: 0,
                    offsetY: -earTwitch * 0.5,
                    angleDeg: sway + earTwitch
                )
            }

        case .sleep:
            switch sleepPhase {
            case .yawning:
                return MicroTransform(scaleX: 0.95, scaleY: 1.06, offsetX: 0, offsetY: -2.0, angleDeg: -1.8)
            case .settling:
                return MicroTransform(scaleX: 1.04, scaleY: 0.94, offsetX: 0, offsetY: 3.0, angleDeg: 0)
            default:
                let breath = sin(t * 1.5) * 0.028
                let twitch = pow(max(0.0, sin(t * 1.35)), 18.0) * 1.6
                return MicroTransform(
                    scaleX: 1.02 - breath * 0.5,
                    scaleY: 0.97 + breath,
                    offsetX: 0,
                    offsetY: 3.0 - twitch * 0.4,
                    angleDeg: twitch
                )
            }

        case .work:
            let tap = abs(sin(t * 10.5))
            let tapBob = tap * 3.4
            let lean = 2.6 + sin(t * 2.2) * 1.6
            return MicroTransform(
                scaleX: 1.0 + tap * 0.028,
                scaleY: 1.0 - tap * 0.028,
                offsetX: 0,
                offsetY: tapBob,
                angleDeg: lean
            )

        case .happy:
            if ambientKind == .stretch {
                let stretchWave = sin(t * 2.5)
                return MicroTransform(
                    scaleX: 1.0 + stretchWave * 0.07,
                    scaleY: 1.0 - stretchWave * 0.05,
                    offsetX: 0,
                    offsetY: stretchWave < 0 ? stretchWave * 3.0 : 1.0,
                    angleDeg: stretchWave * 2.5
                )
            }
            if ambientKind == .rollOnBack {
                let roll = sin(t * 4.5)
                return MicroTransform(
                    scaleX: 1.02,
                    scaleY: 0.97,
                    offsetX: roll * 2.5,
                    offsetY: 1.5,
                    angleDeg: roll * 11.0
                )
            }
            let bouncePhase = abs(sin(t * 7.0))
            let bounce = -bouncePhase * 6.0
            let wiggle = sin(t * 7.0) * 3.8
            let stretch = bouncePhase * 0.045
            return MicroTransform(
                scaleX: 1.0 - stretch * 0.5,
                scaleY: 1.0 + stretch,
                offsetX: 0,
                offsetY: bounce,
                angleDeg: wiggle
            )

        case .angry:
            let puff = 1.06 + sin(t * 5.0) * 0.015
            if isSulking {
                let annoyedSigh = sin(t * 2.4)
                return MicroTransform(
                    scaleX: puff,
                    scaleY: 0.97 + annoyedSigh * 0.015,
                    offsetX: 0,
                    offsetY: 1.5,
                    angleDeg: -3.5 + annoyedSigh * 1.2
                )
            }
            let stomp = pow(max(0.0, sin(t * 8.0)), 6.0) * 2.5
            return MicroTransform(
                scaleX: puff,
                scaleY: 0.96,
                offsetX: 0,
                offsetY: stomp,
                angleDeg: sin(t * 10.0) * 2.2
            )

        case .alert:
            let pop = -4.0 + sin(t * 7.0) * 1.0
            return MicroTransform(
                scaleX: 0.96,
                scaleY: 1.05,
                offsetX: 0,
                offsetY: pop,
                angleDeg: sin(t * 6.0) * 1.0
            )

        case .walk:
            let step = abs(sin(t * 10.0))
            let strideBob = -step * 3.8
            let strideTilt = sin(t * 10.0) * 3.0 + 1.8
            let contactSquash = (1.0 - step) * 0.025
            return MicroTransform(
                scaleX: 1.0 + contactSquash,
                scaleY: 1.0 - contactSquash,
                offsetX: 0,
                offsetY: strideBob,
                angleDeg: strideTilt
            )

        case .chase:
            let dash = abs(sin(t * 16.0))
            let dashBob = -dash * 5.2
            return MicroTransform(
                scaleX: 1.07 - dash * 0.03,
                scaleY: 0.91 + dash * 0.04,
                offsetX: 0,
                offsetY: dashBob,
                angleDeg: 7.5 + sin(t * 16.0) * 2.0
            )

        case .jump:
            let arc = abs(sin(t * 6.5))
            return MicroTransform(
                scaleX: 0.94 + (1.0 - arc) * 0.10,
                scaleY: 1.06 - (1.0 - arc) * 0.08,
                offsetX: 0,
                offsetY: -arc * 10.0,
                angleDeg: sin(t * 6.5) * 2.5
            )

        case .dance:
            let beat = sin(t * 7.5)
            let bounce = -abs(beat) * 4.5
            let sway = beat * 6.5
            let pulse = (rhythmicBob ? beat : abs(beat)) * 0.035
            return MicroTransform(
                scaleX: 1.0 - pulse,
                scaleY: 1.0 + pulse,
                offsetX: beat * 1.5,
                offsetY: bounce,
                angleDeg: sway
            )
        }
    }
}

private struct ClosedEyesOverlay: View {
    let size: CGSize

    var body: some View {
        HStack(spacing: size.width * 0.16) {
            ZStack {
                Capsule()
                    .fill(Color(red: 0.98, green: 0.96, blue: 0.94))
                    .frame(width: size.width * 0.13, height: size.height * 0.10)
                Capsule()
                    .fill(Color(red: 0.18, green: 0.16, blue: 0.22))
                    .frame(width: size.width * 0.11, height: max(2.5, size.height * 0.025))
            }
            ZStack {
                Capsule()
                    .fill(Color(red: 0.98, green: 0.96, blue: 0.94))
                    .frame(width: size.width * 0.13, height: size.height * 0.10)
                Capsule()
                    .fill(Color(red: 0.18, green: 0.16, blue: 0.22))
                    .frame(width: size.width * 0.11, height: max(2.5, size.height * 0.025))
            }
        }
        .offset(y: size.height * 0.05)
        .allowsHitTesting(false)
    }
}

private struct HeadphonesOverlay: View {
    let size: CGSize

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.56, to: 0.94)
                .stroke(Color(red: 0.28, green: 0.44, blue: 0.72), lineWidth: max(3, size.width * 0.045))
                .frame(width: size.width * 0.58, height: size.height * 0.56)
                .offset(y: -size.height * 0.08)

            HStack(spacing: size.width * 0.48) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.92, green: 0.42, blue: 0.54))
                    .frame(width: size.width * 0.09, height: size.height * 0.17)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.92, green: 0.42, blue: 0.54))
                    .frame(width: size.width * 0.09, height: size.height * 0.17)
            }
            .offset(y: -size.height * 0.07)
        }
        .allowsHitTesting(false)
    }
}

private struct ToyMouseOverlay: View {
    let size: CGSize
    let facingRight: Bool
    let t: TimeInterval

    var body: some View {
        let mW = max(16.0, size.width * 0.16)
        let mH = max(10.0, mW * 0.58)
        let scurryY = -abs(sin(t * 16.0)) * 2.8
        let scurryX = sin(t * 11.0) * 2.2
        let tailWag = sin(t * 20.0) * 3.0

        ZStack {
            // Curly pink tail trailing behind the mouse
            Path { path in
                path.move(to: CGPoint(x: mW * 0.05, y: mH * 0.58))
                path.addQuadCurve(
                    to: CGPoint(x: -mW * 0.52, y: mH * 0.25 + tailWag),
                    control: CGPoint(x: -mW * 0.28, y: mH * 0.92 - tailWag * 0.5)
                )
            }
            .stroke(Color(red: 0.94, green: 0.58, blue: 0.68), style: StrokeStyle(lineWidth: max(1.4, mH * 0.14), lineCap: .round))
            .frame(width: mW, height: mH)

            // Mouse body
            Capsule()
                .fill(Color(red: 0.68, green: 0.70, blue: 0.75))
                .overlay(Capsule().stroke(Color(red: 0.32, green: 0.34, blue: 0.40), lineWidth: 1))
                .frame(width: mW, height: mH)

            // Round ear with pink inner
            Circle()
                .fill(Color(red: 0.72, green: 0.74, blue: 0.78))
                .overlay(Circle().fill(Color(red: 0.96, green: 0.68, blue: 0.76)).padding(mH * 0.10))
                .frame(width: mH * 0.55, height: mH * 0.55)
                .offset(x: mW * 0.10, y: -mH * 0.38)

            // Eye + tiny pink nose
            Circle()
                .fill(Color.black)
                .frame(width: max(2, mH * 0.18), height: max(2, mH * 0.18))
                .offset(x: mW * 0.25, y: -mH * 0.10)

            Circle()
                .fill(Color(red: 0.96, green: 0.45, blue: 0.58))
                .frame(width: max(2.4, mH * 0.24), height: max(2.4, mH * 0.24))
                .offset(x: mW * 0.48, y: 0)
        }
        .scaleEffect(x: facingRight ? 1 : -1, y: 1)
        .position(
            x: (facingRight ? size.width * 0.87 : size.width * 0.13) + scurryX,
            y: size.height * 0.86 + scurryY
        )
    }
}

private struct ParticleGlyphView: View {
    let particle: EffectParticle
    let frameSize: CGSize

    private var swiftUIColor: Color {
        Color(
            red: particle.colorTint.red,
            green: particle.colorTint.green,
            blue: particle.colorTint.blue
        )
    }

    var body: some View {
        let baseSize = max(10.0, min(frameSize.width, frameSize.height) * 0.14) * particle.scale

        Group {
            switch particle.kind {
            case .zzz:
                let labels = ["z", "Zz", "Zzz"]
                Text(labels[particle.glyphIndex % labels.count])
                    .font(.system(size: baseSize * 0.95, weight: .bold, design: .rounded))
                    .foregroundStyle(swiftUIColor)
                    .shadow(color: .black.opacity(0.25), radius: 1, x: 0, y: 1)

            case .hearts:
                Image(systemName: "heart.fill")
                    .font(.system(size: baseSize * 0.85))
                    .foregroundStyle(swiftUIColor)

            case .sparkles:
                Image(systemName: "sparkle")
                    .font(.system(size: baseSize * 0.9, weight: .bold))
                    .foregroundStyle(swiftUIColor)

            case .steam:
                Circle()
                    .fill(swiftUIColor.opacity(0.85))
                    .frame(width: baseSize * 0.8, height: baseSize * 0.8)
                    .overlay(Circle().stroke(Color.gray.opacity(0.35), lineWidth: 0.75))

            case .dust:
                Circle()
                    .fill(swiftUIColor.opacity(0.75))
                    .frame(width: baseSize * 0.75, height: baseSize * 0.55)

            case .speedLines:
                RoundedRectangle(cornerRadius: 2)
                    .fill(swiftUIColor.opacity(0.7))
                    .frame(width: baseSize * 1.4, height: max(2, baseSize * 0.16))

            case .alertSymbol:
                Text("!")
                    .font(.system(size: baseSize * 1.1, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(swiftUIColor))

            case .musicNotes:
                Image(systemName: particle.glyphIndex % 2 == 0 ? "music.note" : "music.notes")
                    .font(.system(size: baseSize * 0.9, weight: .semibold))
                    .foregroundStyle(swiftUIColor)

            case .purrWaves:
                Text("~")
                    .font(.system(size: baseSize, weight: .bold, design: .rounded))
                    .foregroundStyle(swiftUIColor)

            case .motionTrail:
                Capsule()
                    .fill(swiftUIColor.opacity(0.45))
                    .frame(width: baseSize * 0.65, height: baseSize * 1.1)

            case .sweatDrop:
                Image(systemName: "drop.fill")
                    .font(.system(size: baseSize * 0.8))
                    .foregroundStyle(swiftUIColor)

            case .rainCloud:
                Image(systemName: "cloud.rain.fill")
                    .font(.system(size: baseSize * 1.05))
                    .foregroundStyle(swiftUIColor)

            case .groundShake, .redOutline, .closedEyes, .headphones, .rhythmicBob, .toyMouse:
                EmptyView()
            }
        }
    }
}
