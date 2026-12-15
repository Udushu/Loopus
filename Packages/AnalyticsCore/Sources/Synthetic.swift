import Foundation
import Domain

/// Deterministic 64-bit generator (SplitMix64). Same seed, same sequence, on every platform.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform value in [0, 1).
    public mutating func nextUnit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}

/// Generates synthetic, clearly non-patient CGM data for demo mode and tests.
/// The output is a pure function of the parameters.
public struct SyntheticCGMGenerator: Sendable {
    public static let source = "synthetic-demo"

    public let seed: UInt64
    public let interval: TimeInterval
    /// Added to UTC to get the clock time of the daily pattern.
    public let clockOffset: TimeInterval
    /// Clock hours after which glucose rises for an hour and then falls. Nil gives the two broad bumps.
    public let mealHours: [Double]?

    public init(seed: UInt64 = 42, interval: TimeInterval = 5 * 60, clockOffset: TimeInterval = 0, mealHours: [Double]? = nil) {
        self.seed = seed
        self.interval = interval
        self.clockOffset = clockOffset
        self.mealHours = mealHours
    }

    /// Samples ending at the last whole interval at or before `end`, covering `hours`.
    /// - Parameter gaps: sample index ranges (0 = oldest) to omit, so demo charts show missing data.
    public func generate(endingAt end: Date, hours: Int, gaps: [Range<Int>] = []) -> [GlucoseSample] {
        let count = max(0, hours * Int(3600 / interval))
        guard count > 0 else { return [] }
        let alignedEnd = Date(timeIntervalSince1970: (end.timeIntervalSince1970 / interval).rounded(.down) * interval)
        let start = alignedEnd.addingTimeInterval(-Double(count - 1) * interval)

        var rng = SplitMix64(seed: seed)
        var values: [Double] = []
        values.reserveCapacity(count)
        var noise = 0.0
        for i in 0..<count {
            let t = start.addingTimeInterval(Double(i) * interval).timeIntervalSince1970
            let hourOfDay = ((t + clockOffset) / 3600).truncatingRemainder(dividingBy: 24)
            // Smooth daily pattern plus two meal-like bumps and AR(1) noise. Purely illustrative.
            var g = 135 + 35 * sin(2 * .pi * hourOfDay / 24)
            if let mealHours {
                for hour in mealHours { g += 65 * mealRise(hourOfDay - hour) }
            } else {
                g += 60 * bump(hourOfDay, centre: 8.5, width: 1.2)
                g += 75 * bump(hourOfDay, centre: 18.5, width: 1.5)
            }
            noise = 0.85 * noise + (rng.nextUnit() - 0.5) * 10
            g += noise
            values.append(min(400, max(40, g)))
        }

        var samples: [GlucoseSample] = []
        samples.reserveCapacity(count)
        for i in 0..<count where !gaps.contains(where: { $0.contains(i) }) {
            let slope = i > 0 ? (values[i] - values[i - 1]) / (interval / 60) : 0
            let date = start.addingTimeInterval(Double(i) * interval)
            samples.append(GlucoseSample(
                id: "synthetic-\(seed)-\(Int(date.timeIntervalSince1970))",
                measuredAt: date,
                glucose: GlucoseValue(mgdL: values[i].rounded()),
                trend: i > 0 ? GlucoseTrend.fromSlope(mgdLPerMinute: slope) : .unknown,
                source: Self.source
            ))
        }
        return samples
    }

    /// 0 before the meal, 1 an hour after it, then a slower fall.
    private func mealRise(_ hours: Double) -> Double {
        guard hours > 0 else { return 0 }
        let x = hours * exp(1 - hours)
        return x * x
    }

    private func bump(_ x: Double, centre: Double, width: Double) -> Double {
        let d = (x - centre) / width
        return exp(-0.5 * d * d)
    }
}

/// A synthetic forecast point. Forecasts are always displayed distinctly from observations.
public struct ForecastPoint: Sendable, Hashable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let glucose: GlucoseValue

    public init(date: Date, glucose: GlucoseValue) {
        self.date = date
        self.glucose = glucose
    }
}

public enum SyntheticForecast {
    /// One made-up forecast per reading, shaped like Loop's uploads: the latest slope decays towards flat.
    public static func history(for samples: [GlucoseSample], minutes: Int = 125, step: TimeInterval = 5 * 60) -> [LoopForecast] {
        guard samples.count >= 2 else { return [] }
        var result: [LoopForecast] = []
        result.reserveCapacity(samples.count)
        for i in 1..<samples.count {
            let points = generate(after: [samples[i - 1], samples[i]], minutes: minutes, step: step)
            guard !points.isEmpty else { continue }
            result.append(LoopForecast(id: "forecast-\(samples[i].id)", issuedAt: samples[i].measuredAt, startAt: samples[i].measuredAt,
                                       interval: step, valuesMgdL: points.map { $0.glucose.mgdL }))
        }
        return result
    }

    /// Illustrative forecast that decays the latest slope towards flat. Not a Loop prediction.
    public static func generate(after samples: [GlucoseSample], minutes: Int = 60, step: TimeInterval = 5 * 60) -> [ForecastPoint] {
        guard samples.count >= 2 else { return [] }
        let last = samples[samples.count - 1]
        let prev = samples[samples.count - 2]
        let dt = last.measuredAt.timeIntervalSince(prev.measuredAt)
        guard dt > 0 else { return [] }
        let slopePerStep = (last.glucose.mgdL - prev.glucose.mgdL) / dt * step
        var points = [ForecastPoint(date: last.measuredAt, glucose: last.glucose)]
        var value = last.glucose.mgdL
        var s = slopePerStep
        for k in 1...max(1, Int(Double(minutes * 60) / step)) {
            s *= 0.8
            value = min(400, max(40, value + s))
            points.append(ForecastPoint(date: last.measuredAt.addingTimeInterval(Double(k) * step), glucose: GlucoseValue(mgdL: value)))
        }
        return points
    }
}
