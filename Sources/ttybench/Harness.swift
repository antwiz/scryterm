import Darwin
import Foundation

/// Which direction is an improvement.
enum Better: String, Codable {
    case lower
    case higher
}

/// One benchmark's result.
struct Measurement: Codable {
    let name: String
    let unit: String
    let better: Better
    /// Allowed drift before a comparison calls it a regression, as a fraction.
    /// Timings are noisy and get more room; allocation sizes are
    /// deterministic and get almost none.
    let tolerance: Double
    let median: Double
    let p90: Double
    let min: Double
    let samples: Int
}

/// A full run, with enough context to know whether two runs are comparable.
struct Report: Codable {
    let machine: String
    let os: String
    let commit: String
    let date: String
    var measurements: [Measurement]
}

enum Harness {
    /// Asks for performance cores.
    ///
    /// A process started from a background job inherits a low QoS, and on
    /// Apple Silicon low-QoS work is scheduled onto the efficiency cores --
    /// roughly three times slower, uniformly, which reads exactly like a
    /// regression across every CPU-bound benchmark. A gate that depends on
    /// how it was launched is not a gate.
    static func pinToPerformanceCores() {
        // Clear any process-wide background demotion first; a thread QoS
        // request is capped by it otherwise.
        setpriority(PRIO_DARWIN_PROCESS, 0, 0)
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
    }

    /// Benchmarks whose code almost no change touches. If one of these moves
    /// beyond tolerance, the machine changed between runs -- scheduling,
    /// thermals, another load -- and every other comparison in the run is
    /// suspect. Re-record the baseline if a change genuinely touches them.
    static let controls: Set<String> = ["vt.write"]

    /// Times `body` repeatedly and summarises.
    ///
    /// Warmup runs are discarded: the first frames fill the glyph atlas and
    /// the first parses fault pages in, and neither is the steady state a
    /// running terminal lives in.
    /// `batch` calls are timed together per sample and divided. A call of a
    /// few hundred nanoseconds is only a handful of timer ticks (41.7 ns on
    /// Apple silicon), so timed alone it reads in steps of 14% and a 25%
    /// tolerance is under two ticks; batched, the tick is lost in the noise.
    static func time(
        _ name: String,
        warmup: Int = 5,
        iterations: Int = 50,
        batch: Int = 1,
        tolerance: Double = 0.15,
        _ body: () throws -> Void
    ) rethrows -> Measurement {
        for _ in 0..<warmup { try body() }

        let clock = ContinuousClock()
        var samples: [Double] = []
        samples.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let elapsed = try clock.measure {
                for _ in 0..<batch { try body() }
            }
            samples.append(microseconds(elapsed) / Double(batch))
        }
        return summarise(name, unit: "µs", better: .lower, tolerance: tolerance, samples)
    }

    /// Measures throughput: `body` processes `bytes` per call.
    static func throughput(
        _ name: String,
        bytes: Int,
        warmup: Int = 3,
        iterations: Int = 20,
        tolerance: Double = 0.15,
        _ body: () throws -> Void
    ) rethrows -> Measurement {
        for _ in 0..<warmup { try body() }

        let clock = ContinuousClock()
        var samples: [Double] = []
        for _ in 0..<iterations {
            let elapsed = try clock.measure { try body() }
            let seconds = max(1e-9, microseconds(elapsed) / 1_000_000)
            samples.append(Double(bytes) / seconds / 1_048_576)
        }
        return summarise(name, unit: "MiB/s", better: .higher, tolerance: tolerance, samples)
    }

    /// Records a single deterministic quantity, such as an allocation size.
    static func value(
        _ name: String,
        unit: String,
        tolerance: Double = 0.02,
        _ value: Double
    ) -> Measurement {
        Measurement(
            name: name, unit: unit, better: .lower, tolerance: tolerance,
            median: value, p90: value, min: value, samples: 1
        )
    }

    private static func summarise(
        _ name: String,
        unit: String,
        better: Better,
        tolerance: Double,
        _ samples: [Double]
    ) -> Measurement {
        let sorted = samples.sorted()
        func percentile(_ p: Double) -> Double {
            guard !sorted.isEmpty else { return 0 }
            let index = Int((Double(sorted.count - 1) * p).rounded())
            return sorted[index]
        }
        return Measurement(
            name: name, unit: unit, better: better, tolerance: tolerance,
            // Median rather than mean: one scheduler hiccup should not move
            // the number a regression gate compares.
            median: percentile(0.5), p90: percentile(0.9), min: sorted.first ?? 0,
            samples: sorted.count
        )
    }

    private static func microseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1_000_000 + Double(attoseconds) / 1_000_000_000_000
    }

    // MARK: - Environment

    static func machine() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        let name = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return name.isEmpty ? "unknown" : name
    }

    static func os() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    static func commit() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["rev-parse", "--short", "HEAD"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return "unknown" }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Comparison

    struct Verdict {
        let name: String
        let baseline: Double
        let current: Double
        let unit: String
        /// Signed fractional change, positive meaning worse.
        let regression: Double
        let tolerance: Double

        var failed: Bool { regression > tolerance }
        var improved: Bool { regression < -tolerance }
    }

    static func compare(_ current: Report, against baseline: Report) -> [Verdict] {
        let previous = Dictionary(
            baseline.measurements.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }
        )
        return current.measurements.compactMap { measurement in
            guard let old = previous[measurement.name], old.median > 0 else { return nil }
            let change = (measurement.median - old.median) / old.median
            // Normalise so positive always means "got worse".
            let regression = measurement.better == .lower ? change : -change
            return Verdict(
                name: measurement.name,
                baseline: old.median,
                current: measurement.median,
                unit: measurement.unit,
                regression: regression,
                tolerance: measurement.tolerance
            )
        }
    }
}
