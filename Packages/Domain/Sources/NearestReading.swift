import Foundation

extension GlucoseSample {
    /// The reading closest in time to `date`, for the reading callout on the Live chart. Display only.
    /// - Parameter samples: readings sorted by `measuredAt`, oldest first.
    /// - Returns: nil when there are no readings. When two readings are equally close, the older one.
    ///   The reading is returned as measured: nothing is interpolated, so a point in a gap gets the
    ///   reading at the edge of the gap, with its own time.
    public static func nearest(to date: Date, in samples: [GlucoseSample]) -> GlucoseSample? {
        guard !samples.isEmpty else { return nil }
        // First index with measuredAt >= date.
        var low = 0, high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].measuredAt < date { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return samples[0] }
        if low == samples.count { return samples[samples.count - 1] }
        let before = samples[low - 1], after = samples[low]
        return date.timeIntervalSince(before.measuredAt) <= after.measuredAt.timeIntervalSince(date) ? before : after
    }
}
