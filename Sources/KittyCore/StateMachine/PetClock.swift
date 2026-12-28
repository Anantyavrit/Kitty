import Foundation

/// Injectable time source so behavior timers and expiration logic are deterministically testable.
public protocol PetClock: Sendable {
    var now: Date { get }
}

public struct SystemPetClock: PetClock {
    public init() {}
    public var now: Date { Date() }
}
