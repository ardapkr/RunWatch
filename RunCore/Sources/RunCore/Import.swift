import Foundation

/// Heart rate recorded elsewhere (the band's own workout, synced through Huawei Health to Apple Health),
/// merged into a run's log after the fact so laps, zones and the TCX get heart rate too.
public enum HeartRateImport {
    /// Sparse samples → 1 Hz `.hr` events, linear between samples up to `maxGap` seconds apart
    /// (bands store a sample every few seconds to a minute). Longer gaps stay empty, like a lost strap.
    public static func densify(_ samples: [(t: Date, bpm: Int)], maxGap: Double = 120) -> [LogEvent] {
        let s = samples.filter { $0.bpm > 0 }.sorted { $0.t < $1.t }
        guard let first = s.first else { return [] }
        var out = [LogEvent.heartRate(first.bpm, at: first.t)]
        for (a, b) in zip(s, s.dropFirst()) {
            let gap = b.t.timeIntervalSince(a.t)
            if gap <= 0 { continue }  // duplicate from a second source
            if gap <= maxGap {
                var x = 1.0
                while x < gap {
                    let bpm = Double(a.bpm) + Double(b.bpm - a.bpm) * x / gap
                    out.append(.heartRate(Int(bpm.rounded()), at: a.t.addingTimeInterval(x)))
                    x += 1
                }
            }
            out.append(.heartRate(b.bpm, at: b.t))
        }
        return out
    }

    /// `events` with `hr` added in time order, keeping only heart rate from the run's first event up to (not at) its last.
    /// A run that already has heart rate of its own is returned unchanged.
    public static func merge(_ events: [LogEvent], with hr: [LogEvent]) -> [LogEvent] {
        guard !events.contains(where: { $0.k == .hr }), let start = events.first?.t, let end = events.last?.t else {
            return events
        }
        let own = events.enumerated().map { (e: $0.element, src: 0, i: $0.offset) }
        let added = hr.filter { $0.t >= start && $0.t < end }.enumerated().map { (e: $0.element, src: 1, i: $0.offset) }
        // At equal times the run's own event goes first, so a marker still opens the lap its heart rate belongs to.
        return (own + added).sorted { ($0.e.t, $0.src, $0.i) < ($1.e.t, $1.src, $1.i) }.map { $0.e }
    }
}
