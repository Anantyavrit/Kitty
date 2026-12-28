import CoreGraphics
import Foundation

public struct MovementStep: Sendable, Equatable {
    public let origin: CGPoint
    public let facingRight: Bool
    public let didMove: Bool

    public init(origin: CGPoint, facingRight: Bool, didMove: Bool) {
        self.origin = origin
        self.facingRight = facingRight
        self.didMove = didMove
    }
}

/// Computes Kitty's screen-clamped movement steps for follow mode, sulk facing, and ambient wandering.
public final class MovementController {
    public static let followWalkSpeed: CGFloat = 170.0
    public static let followChaseSpeed: CGFloat = 250.0
    public static let strollSpeed: CGFloat = 95.0
    public static let chaseSpeed: CGFloat = 215.0

    private var randomSource: any RandomSource
    private var wanderTargetCenter: CGPoint?
    public private(set) var facingRight: Bool = true

    public init(randomSource: any RandomSource = SystemRandomSource()) {
        self.randomSource = randomSource
    }

    public func resetWanderTarget() {
        wanderTargetCenter = nil
    }

    public func step(
        currentOrigin: CGPoint,
        petSize: CGSize,
        snapshot: MoodDecisionSnapshot,
        cursorLocation: CGPoint?,
        screens: [ScreenDescriptor],
        deltaTime: TimeInterval
    ) -> MovementStep {
        guard deltaTime > 0, !screens.isEmpty, !snapshot.isBehaviorPaused, !snapshot.isSafetyShutdownActive else {
            return MovementStep(origin: currentOrigin, facingRight: facingRight, didMove: false)
        }

        let dt = CGFloat(min(0.1, deltaTime))
        let petCenter = CGPoint(
            x: currentOrigin.x + petSize.width * 0.5,
            y: currentOrigin.y + petSize.height * 0.5
        )

        // During 30-second sulk, turn Kitty away from the cursor.
        if snapshot.shouldFaceAwayFromCursor, let cursorLocation {
            wanderTargetCenter = nil
            let dx = cursorLocation.x - petCenter.x
            if abs(dx) > 4.0 {
                facingRight = dx < 0
            }
            return MovementStep(origin: currentOrigin, facingRight: facingRight, didMove: false)
        }

        if snapshot.activeIntent?.movementTarget == .cursor,
           let cursorLocation {
            wanderTargetCenter = nil
            let dx = cursorLocation.x - petCenter.x
            let dy = cursorLocation.y - petCenter.y
            let dist = hypot(dx, dy)

            if abs(dx) > 2.0 {
                facingRight = dx >= 0
            }

            if dist <= MoodDecisionEngine.followStopDistance {
                return MovementStep(origin: currentOrigin, facingRight: facingRight, didMove: false)
            }

            let speed = snapshot.state == .chase ? Self.followChaseSpeed : Self.followWalkSpeed
            let stepDist = min(speed * dt, dist - MoodDecisionEngine.followStopDistance)
            guard stepDist > 0.1 else {
                return MovementStep(origin: currentOrigin, facingRight: facingRight, didMove: false)
            }

            let nx = currentOrigin.x + (dx / dist) * stepDist
            let ny = currentOrigin.y + (dy / dist) * stepDist
            let clamped = WindowPlacementCalculator.clampOrigin(
                CGPoint(x: nx, y: ny),
                petSize: petSize,
                screens: screens
            )
            let moved = hypot(clamped.origin.x - currentOrigin.x, clamped.origin.y - currentOrigin.y) > 0.05
            return MovementStep(origin: clamped.origin, facingRight: facingRight, didMove: moved)
        }

        if case .ambientPoint = snapshot.activeIntent?.movementTarget {
            let speed = snapshot.state == .chase ? Self.chaseSpeed : Self.strollSpeed
            let activeScreen = WindowPlacementCalculator.clampOrigin(currentOrigin, petSize: petSize, screens: screens).screen
                ?? screens[0]

            if wanderTargetCenter == nil || !activeScreen.visibleFrame.contains(wanderTargetCenter!) {
                wanderTargetCenter = pickRandomTargetCenter(in: activeScreen.visibleFrame, petSize: petSize)
            }

            if let target = wanderTargetCenter {
                let dx = target.x - petCenter.x
                let dy = target.y - petCenter.y
                let dist = hypot(dx, dy)
                if dist <= 12.0 {
                    wanderTargetCenter = pickRandomTargetCenter(in: activeScreen.visibleFrame, petSize: petSize)
                    return MovementStep(origin: currentOrigin, facingRight: facingRight, didMove: false)
                }

                if abs(dx) > 2.0 {
                    facingRight = dx >= 0
                }
                let stepDist = min(speed * dt, dist)
                let nx = currentOrigin.x + (dx / dist) * stepDist
                let ny = currentOrigin.y + (dy / dist) * stepDist
                let clamped = WindowPlacementCalculator.clampOrigin(
                    CGPoint(x: nx, y: ny),
                    petSize: petSize,
                    screens: screens
                )
                let moved = hypot(clamped.origin.x - currentOrigin.x, clamped.origin.y - currentOrigin.y) > 0.05
                return MovementStep(origin: clamped.origin, facingRight: facingRight, didMove: moved)
            }
        } else {
            wanderTargetCenter = nil
        }

        return MovementStep(origin: currentOrigin, facingRight: facingRight, didMove: false)
    }

    private func pickRandomTargetCenter(in visibleFrame: CGRect, petSize: CGSize) -> CGPoint {
        let minX = Double(visibleFrame.minX + petSize.width * 0.5)
        let maxX = max(minX, Double(visibleFrame.maxX - petSize.width * 0.5))
        let minY = Double(visibleFrame.minY + petSize.height * 0.5)
        let maxY = max(minY, Double(visibleFrame.maxY - petSize.height * 0.5))
        let tx = minX < maxX ? randomSource.nextDouble(in: minX...maxX) : minX
        let ty = minY < maxY ? randomSource.nextDouble(in: minY...maxY) : minY
        return CGPoint(x: tx, y: ty)
    }
}
