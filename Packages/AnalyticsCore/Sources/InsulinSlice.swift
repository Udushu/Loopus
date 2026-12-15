import Domain
import Foundation

/// Binary search over sorted data.
enum SortedSearch {
    /// The first index for which `isPast` is true. `isPast` must be false, then true.
    static func firstIndex(count: Int, _ isPast: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if isPast(mid) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}

extension Array {
    /// The elements with a time in `interval`. The array must be sorted by that time.
    func slice(in interval: HalfOpenDateInterval, by time: (Element) -> Date) -> ArraySlice<Element> {
        let first = SortedSearch.firstIndex(count: count) { time(self[$0]) >= interval.start }
        let last = SortedSearch.firstIndex(count: count) { time(self[$0]) >= interval.end }
        return self[first..<Swift.max(first, last)]
    }
}

extension InsulinTally {
    /// Insulin and carbs over any set of non-overlapping intervals, with the rules of `insulin.report`.
    /// Time outside the reconstruction's window is not counted at all, so pass a window that holds `parts`.
    public init(basal: BasalReconstruction, log: TreatmentLog, parts: [HalfOpenDateInterval]) {
        self.init()
        let segments = basal.segments
        for part in parts {
            var i = SortedSearch.firstIndex(count: segments.count) { segments[$0].end > part.start }
            while i < segments.count, segments[i].start < part.end {
                let seconds = min(segments[i].end, part.end).timeIntervalSince(max(segments[i].start, part.start))
                if seconds > 0 { add(segments[i], seconds: seconds) }
                i += 1
            }
            for b in log.boluses.slice(in: part, by: { $0.at }) {
                boluses[b.kind, default: Bolus()].count += 1
                boluses[b.kind, default: Bolus()].units += b.units
                if b.stoppedEarly { stoppedEarly += 1 }
            }
            unquantifiedBoluses += log.unquantifiedBoluses.slice(in: part, by: { $0.at }).count
            for c in log.carbs.slice(in: part, by: { $0.at }) {
                carbGrams += c.grams
                carbEntries += 1
            }
        }
    }
}

extension TreatmentLog {
    /// Overrides as they ran: each ends at its planned end or when the next one starts.
    func overrideSpans(in interval: HalfOpenDateInterval) -> [HalfOpenDateInterval] {
        var result: [HalfOpenDateInterval] = []
        for (i, o) in overrides.enumerated() {
            let next = i + 1 < overrides.count ? overrides[i + 1].start : Date.distantFuture
            let end = min(o.end ?? .distantFuture, next)
            if let part = HalfOpenDateInterval(start: o.start, end: end)?.intersection(interval) { result.append(part) }
        }
        return result
    }
}
