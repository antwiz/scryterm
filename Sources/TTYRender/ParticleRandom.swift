/// SplitMix64: fast, seedable, and good enough to scatter sparks.
///
/// Seeded rather than system randomness so a burst looks the same from run
/// to run, which is what lets a screenshot of one be compared with the last.
struct ParticleRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// A value in 0..<1.
    mutating func unit() -> Float {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24)
    }
}
