import CoreGraphics
import Foundation

public enum FocusActivityPhase: String, Sendable, Equatable {
    case inactive
    case focusing
    case onBreak
}

public enum FileHolderActivityEvent: String, Sendable, Equatable {
    case filesAdded
    case fileDraggedOut
    case fileMissing
}

/// Aggregates passive local activity signals (cursor movement, drags, idle time, and
/// phase-3/4/5 status inputs) without inspecting key identity, clipboard contents, or track names.
public final class ActivityMonitor {
    public static let shortIdleThreshold: TimeInterval = 5.0
    public static let longIdleThreshold: TimeInterval = 45.0
    public static let typingActivityWindow: TimeInterval = 3.5

    public static let largeDragDistanceThreshold: CGFloat = 120.0
    public static let dragWindowSeconds: TimeInterval = 60.0
    public static let dragTriggerCount: Int = 3

    public static let cursorPassWindowSeconds: TimeInterval = 5.0
    public static let cursorPassTriggerCount: Int = 3
    public static let cursorPassDebounceSeconds: TimeInterval = 0.12

    public private(set) var lastUserActivityAt: Date
    public private(set) var lastTypingDetectedAt: Date?
    public private(set) var isMusicPlaying: Bool = false
    public private(set) var focusPhase: FocusActivityPhase = .inactive
    public private(set) var wasLongIdle: Bool = false

    private var recentLargeDragTimestamps: [Date] = []
    private var recentCursorPassTimestamps: [Date] = []
    private var recentRapidClickTimestamps: [Date] = []
    private var recentSleepInterruptTimestamps: [Date] = []
    private var recentChaseCancelTimestamps: [Date] = []
    private var wasCursorOverPet: Bool = false
    private var lastCursorEnterAt: Date?

    private var previousCursorLocation: CGPoint?
    private var previousCursorSampleAt: Date?
    public private(set) var estimatedCursorSpeed: CGFloat = 0

    public init(now: Date = Date()) {
        self.lastUserActivityAt = now
    }

    public func idleDuration(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(lastUserActivityAt))
    }

    public func isShortIdle(at now: Date) -> Bool {
        idleDuration(at: now) >= Self.shortIdleThreshold
    }

    public func isLongIdle(at now: Date) -> Bool {
        let longIdle = idleDuration(at: now) >= Self.longIdleThreshold
        if longIdle {
            wasLongIdle = true
        }
        return longIdle
    }

    /// Marks user presence and returns true if Kitty was in long idle and should wake gently.
    @discardableResult
    public func markUserReturnedIfLongIdle(at now: Date) -> Bool {
        let wokeFromLongIdle = wasLongIdle
        wasLongIdle = false
        lastUserActivityAt = now
        return wokeFromLongIdle
    }

    public func recordTypingActivity(at now: Date) {
        lastTypingDetectedAt = now
        lastUserActivityAt = now
    }

    public func isTypingActive(at now: Date) -> Bool {
        guard let lastTypingDetectedAt else { return false }
        return now.timeIntervalSince(lastTypingDetectedAt) <= Self.typingActivityWindow
    }

    public func setMusicPlaying(_ playing: Bool, at now: Date) {
        isMusicPlaying = playing
        if playing {
            lastUserActivityAt = now
        }
    }

    public func setFocusPhase(_ phase: FocusActivityPhase, at now: Date) {
        focusPhase = phase
        lastUserActivityAt = now
    }

    public func sampleCursorLocation(_ location: CGPoint, at now: Date) {
        if let prev = previousCursorLocation, let prevAt = previousCursorSampleAt {
            let dt = now.timeIntervalSince(prevAt)
            let dist = hypot(location.x - prev.x, location.y - prev.y)
            if dt > 0.001 {
                estimatedCursorSpeed = dist / CGFloat(dt)
            }
            if dist >= 8.0 {
                lastUserActivityAt = now
            }
        }
        previousCursorLocation = location
        previousCursorSampleAt = now
    }

    /// Returns true when 3 cursor passes over Kitty occur within 5 seconds.
    public func recordCursorOverPet(_ isOverPet: Bool, at now: Date) -> Bool {
        let entered = !wasCursorOverPet && isOverPet
        wasCursorOverPet = isOverPet
        guard entered else { return false }

        lastUserActivityAt = now
        if let lastEnter = lastCursorEnterAt,
           now.timeIntervalSince(lastEnter) < Self.cursorPassDebounceSeconds {
            return false
        }
        lastCursorEnterAt = now

        recentCursorPassTimestamps.removeAll { now.timeIntervalSince($0) > Self.cursorPassWindowSeconds }
        recentCursorPassTimestamps.append(now)

        if recentCursorPassTimestamps.count >= Self.cursorPassTriggerCount {
            recentCursorPassTimestamps.removeAll()
            return true
        }
        return false
    }

    /// Returns true when 3 large drags away from the cursor occur within 60 seconds.
    public func recordDrag(
        from startPoint: CGPoint,
        to endPoint: CGPoint,
        referenceCursorPoint: CGPoint? = nil,
        at now: Date
    ) -> Bool {
        lastUserActivityAt = now

        let dragDistance = hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y)
        guard dragDistance >= Self.largeDragDistanceThreshold else {
            return false
        }

        if let ref = referenceCursorPoint {
            let endToRef = hypot(endPoint.x - ref.x, endPoint.y - ref.y)
            let startToRef = hypot(startPoint.x - ref.x, startPoint.y - ref.y)
            if endToRef > 8.0 && endToRef <= startToRef {
                return false
            }
        }

        recentLargeDragTimestamps.removeAll { now.timeIntervalSince($0) > Self.dragWindowSeconds }
        recentLargeDragTimestamps.append(now)

        if recentLargeDragTimestamps.count >= Self.dragTriggerCount {
            recentLargeDragTimestamps.removeAll()
            return true
        }
        return false
    }

    /// Tracks rapid repetitive clicks (>= 6 clicks within 3s) without punishing single clicks.
    public func recordClickForFrustration(at now: Date) -> Bool {
        lastUserActivityAt = now
        recentRapidClickTimestamps.removeAll { now.timeIntervalSince($0) > 3.0 }
        recentRapidClickTimestamps.append(now)
        if recentRapidClickTimestamps.count >= 6 {
            recentRapidClickTimestamps.removeAll()
            return true
        }
        return false
    }

    public func recordSleepInterruption(at now: Date) -> Bool {
        recentSleepInterruptTimestamps.removeAll { now.timeIntervalSince($0) > 45.0 }
        recentSleepInterruptTimestamps.append(now)
        if recentSleepInterruptTimestamps.count >= 3 {
            recentSleepInterruptTimestamps.removeAll()
            return true
        }
        return false
    }

    public func recordChaseCancellation(at now: Date) -> Bool {
        recentChaseCancelTimestamps.removeAll { now.timeIntervalSince($0) > 45.0 }
        recentChaseCancelTimestamps.append(now)
        if recentChaseCancelTimestamps.count >= 3 {
            recentChaseCancelTimestamps.removeAll()
            return true
        }
        return false
    }

    public func reset() {
        recentLargeDragTimestamps.removeAll()
        recentCursorPassTimestamps.removeAll()
        recentRapidClickTimestamps.removeAll()
        recentSleepInterruptTimestamps.removeAll()
        recentChaseCancelTimestamps.removeAll()
        wasCursorOverPet = false
        lastCursorEnterAt = nil
        lastTypingDetectedAt = nil
        isMusicPlaying = false
        focusPhase = .inactive
        wasLongIdle = false
        estimatedCursorSpeed = 0
    }
}
