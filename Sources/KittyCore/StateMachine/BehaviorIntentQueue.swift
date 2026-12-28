import Foundation

/// Priority-ordered queue of expiring and persistent behavior intents.
/// Lower-priority persistent intents remain queued underneath temporary higher-priority
/// interruptions so the previous appropriate behavior restores automatically when an interruption ends.
public final class BehaviorIntentQueue {
    private var intents: [BehaviorIntent] = []

    public init() {}

    public var allActiveIntents: [BehaviorIntent] {
        intents
    }

    public func pruneExpired(at now: Date) {
        intents.removeAll { $0.isExpired(at: now) }
    }

    @discardableResult
    public func enqueue(_ intent: BehaviorIntent, at now: Date) -> Bool {
        pruneExpired(at: now)

        if let current = winningIntent(at: now),
           !current.canBeInterrupted,
           intent.priority <= current.priority,
           intent.reason != current.reason {
            // Respect non-interruptible higher-or-equal priority intents (e.g. sulk, shutdown).
            return false
        }

        if intent.priority >= .directUserInteraction {
            intents.removeAll { $0.priority == .randomAmbient }
        }

        intents.removeAll { $0.reason == intent.reason }
        intents.append(intent)
        return true
    }

    public func remove(reason: BehaviorReason) {
        intents.removeAll { $0.reason == reason }
    }

    public func removeAll(where predicate: (BehaviorIntent) -> Bool) {
        intents.removeAll(where: predicate)
    }

    public func clearAll() {
        intents.removeAll()
    }

    public func contains(reason: BehaviorReason, at now: Date) -> Bool {
        intents.contains { !$0.isExpired(at: now) && $0.reason == reason }
    }

    public func winningIntent(at now: Date) -> BehaviorIntent? {
        intents
            .filter { !$0.isExpired(at: now) }
            .max { lhs, rhs in
                if lhs.priority != rhs.priority {
                    return lhs.priority < rhs.priority
                }
                return lhs.createdAt <= rhs.createdAt
            }
    }
}
