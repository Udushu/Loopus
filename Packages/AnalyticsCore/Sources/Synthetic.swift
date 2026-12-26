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

/// Made-up Loop uploads for cycle replay (ADR 0017): one cycle per reading, 30 s after it, uploaded 20 s later.
/// Not Loop's behaviour, only shaped like it. Every value is a pure function of the readings.
public enum SyntheticReplay {
    public static let device = "loop://synthetic-demo"

    /// The awkward cases a real cache can hold, attached to one reading each.
    public enum Oddity: Sendable, Hashable {
        /// The cycle is uploaded a second time, 40 s later.
        case duplicateUpload
        /// A Loop upload without a cycle time, with a failure, 2.5 min after the cycle.
        case failureWithoutCycleTime
        /// The cycle time is uploaded again 6 min later, with a failure.
        case staleRepeat
        /// The cycle has no forecast.
        case noForecast
    }

    public static func id(for sample: GlucoseSample) -> String { "syn-cycle-\(sample.id)" }

    /// - Parameter samples: sorted by time, oldest first.
    public static func uploads(for samples: [GlucoseSample], oddities: [String: Oddity] = [:]) -> [ReplayTelemetry] {
        var out: [ReplayTelemetry] = []
        out.reserveCapacity(samples.count + oddities.count)
        for (i, s) in samples.enumerated() {
            let loopAt = s.measuredAt.addingTimeInterval(30)
            let uploadedAt = loopAt.addingTimeInterval(20)
            let hours = s.measuredAt.timeIntervalSince1970 / 3600
            // IOB goes below zero for part of each cycle of the made-up pattern: negative IOB is valid.
            let iob = ((1.1 * sin(hours / 2.3) + 0.25 * cos(hours * 1.7) + 0.3) * 100).rounded() / 100
            let cob = max(0, (28 * sin(hours / 3.1 + 1)).rounded())
            let rate = (max(0, 0.8 + 0.6 * sin(hours / 1.9)) * 20).rounded() / 20
            let oddity = oddities[s.id]
            let hasForecast = i > 0 && oddity != .noForecast
            let eventual = hasForecast ? forecastValues(samples[i - 1], s).last : nil
            func telemetry(_ id: String, uploadedAt: Date, loopAt: Date?, failure: String? = nil, full: Bool = true) -> ReplayTelemetry {
                ReplayTelemetry(
                    sourceID: id, uploadedAt: uploadedAt, device: device, hasLoop: true, loopAt: loopAt,
                    loopName: "Loop", loopVersion: "0.0.0-synthetic",
                    iob: full ? iob : nil, iobAt: full ? loopAt : nil, cob: full ? cob : nil, cobAt: full ? loopAt : nil,
                    eventualMgdL: full ? eventual : nil,
                    enactedRate: full ? rate : nil, enactedDurationAsUploaded: full ? 30 : nil, enactedAt: full ? loopAt?.addingTimeInterval(1) : nil,
                    enactedReceived: full ? true : nil, enactedBolusVolume: full ? 0 : nil, failureReason: failure,
                    hasPump: true, pumpClock: uploadedAt.addingTimeInterval(-35), reservoir: 120 - Double(i % 2000) * 0.05,
                    batteryPercent: nil, suspended: false, bolusing: false,
                    forecast: full && hasForecast ? .stored(spacingChecked: true) : .notStored
                )
            }
            out.append(telemetry(id(for: s), uploadedAt: uploadedAt, loopAt: loopAt))
            switch oddity {
            case .duplicateUpload?:
                out.append(telemetry(id(for: s) + "-copy", uploadedAt: uploadedAt.addingTimeInterval(40), loopAt: loopAt))
            case .failureWithoutCycleTime?:
                out.append(telemetry(id(for: s) + "-failed", uploadedAt: loopAt.addingTimeInterval(150), loopAt: nil,
                                     failure: "Synthetic failure: pump did not respond", full: false))
            case .staleRepeat?:
                out.append(telemetry(id(for: s) + "-stale", uploadedAt: loopAt.addingTimeInterval(360), loopAt: loopAt,
                                     failure: "Synthetic failure: no new glucose reading", full: false))
            case .noForecast?, nil:
                break
            }
        }
        return out
    }

    /// The forecast of the upload `id`, nil when it has none. Starts at the reading, 30 s before the cycle.
    public static func forecast(id: String, samples: [GlucoseSample], oddities: [String: Oddity] = [:]) -> LoopForecast? {
        guard let i = samples.firstIndex(where: { Self.id(for: $0) == id || Self.id(for: $0) + "-copy" == id }), i > 0,
              oddities[samples[i].id] != .noForecast else { return nil }
        let s = samples[i]
        return LoopForecast(id: id, issuedAt: s.measuredAt.addingTimeInterval(30), startAt: s.measuredAt, interval: 5 * 60,
                            valuesMgdL: forecastValues(samples[i - 1], s))
    }

    /// The forecasts of all uploads of `samples`, as `forecast(id:samples:oddities:)` gives them one at a time, in one pass.
    /// The first reading has none: its forecast needs the reading before.
    public static func forecasts(for samples: [GlucoseSample], oddities: [String: Oddity] = [:]) -> [LoopForecast] {
        var out: [LoopForecast] = []
        for i in samples.indices.dropFirst() where oddities[samples[i].id] != .noForecast {
            let s = samples[i]
            let values = forecastValues(samples[i - 1], s)
            var ids = [id(for: s)]
            if oddities[s.id] == .duplicateUpload { ids.append(id(for: s) + "-copy") }
            for id in ids {
                out.append(LoopForecast(id: id, issuedAt: s.measuredAt.addingTimeInterval(30), startAt: s.measuredAt,
                                        interval: 5 * 60, valuesMgdL: values))
            }
        }
        return out
    }

    private static func forecastValues(_ previous: GlucoseSample, _ sample: GlucoseSample) -> [Double] {
        SyntheticForecast.generate(after: [previous, sample], minutes: 180).map { $0.glucose.mgdL }
    }
}
