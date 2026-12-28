import Foundation

/// Injectable randomness source for deterministic ambient behavior and movement testing.
public protocol RandomSource: Sendable {
    mutating func nextDouble(in range: ClosedRange<Double>) -> Double
    mutating func nextInt(in range: Range<Int>) -> Int
}

public struct SystemRandomSource: RandomSource {
    public init() {}

    public mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
        Double.random(in: range)
    }

    public mutating func nextInt(in range: Range<Int>) -> Int {
        Int.random(in: range)
    }
}

/// Deterministic SplitMix64 generator for reproducible fixed-seed tests.
public struct SeededRandomSource: RandomSource {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    private mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
        let unit = Double(nextUInt64() >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }

    public mutating func nextInt(in range: Range<Int>) -> Int {
        let span = max(1, range.upperBound - range.lowerBound)
        return range.lowerBound + Int(nextUInt64() % UInt64(span))
    }
}
