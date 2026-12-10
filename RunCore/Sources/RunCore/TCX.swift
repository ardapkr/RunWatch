import Foundation

/// Garmin Training Center XML: carries GPS, distance, heart rate and cadence, and Strava imports it.
/// Treadmill runs simply have no positions, which Strava shows as a run without a map.
public enum TCXWriter {
    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: d)
    }

    static func num(_ x: Double, _ places: Int) -> String { Fmt.decimal(x, places: places) }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    public static func make(start: Date, summary: RunSummary, points: [TrackPoint], notes: String?) -> String {
        var x = """
        <?xml version="1.0" encoding="UTF-8"?>
        <TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2" \
        xmlns:ns3="http://www.garmin.com/xmlschemas/ActivityExtension/v2">
        <Activities><Activity Sport="Running"><Id>\(iso(start))</Id>

        """
        var laps = summary.laps
        if laps.isEmpty {
            laps = [LapSummary(index: 0, name: "Run", kind: .work, startTime: start, duration: summary.activeTime,
                               distance: summary.distance, avgHR: summary.avgHR, maxHR: summary.maxHR,
                               avgPace: nil, compliance: nil)]
        }
        let byLap = Dictionary(grouping: points, by: { summary.laps.isEmpty ? 0 : $0.lap })
        for (pos, lap) in laps.enumerated() {
            let pts = byLap[pos] ?? []
            if lap.duration < 1 && pts.isEmpty { continue }
            x += "<Lap StartTime=\"\(iso(lap.startTime))\">"
            x += "<TotalTimeSeconds>\(num(lap.duration, 1))</TotalTimeSeconds>"
            x += "<DistanceMeters>\(num(lap.distance, 1))</DistanceMeters>"
            x += "<Calories>0</Calories>"
            if let h = lap.avgHR { x += "<AverageHeartRateBpm><Value>\(h)</Value></AverageHeartRateBpm>" }
            if let h = lap.maxHR { x += "<MaximumHeartRateBpm><Value>\(h)</Value></MaximumHeartRateBpm>" }
            x += "<Intensity>\(lap.kind == .recovery ? "Resting" : "Active")</Intensity>"
            x += "<TriggerMethod>Manual</TriggerMethod>"
            if !pts.isEmpty {
                x += "\n<Track>\n"
                for p in pts {
                    x += "<Trackpoint><Time>\(iso(p.t))</Time>"
                    if let lat = p.lat, let lon = p.lon {
                        x += "<Position><LatitudeDegrees>\(num(lat, 7))</LatitudeDegrees><LongitudeDegrees>\(num(lon, 7))</LongitudeDegrees></Position>"
                    }
                    if let a = p.altitude { x += "<AltitudeMeters>\(num(a, 1))</AltitudeMeters>" }
                    x += "<DistanceMeters>\(num(p.distance, 1))</DistanceMeters>"
                    if let h = p.hr { x += "<HeartRateBpm><Value>\(h)</Value></HeartRateBpm>" }
                    if let c = p.cadence, c > 0 {
                        // RunCadence counts one foot (strides per minute), i.e. half of steps per minute.
                        x += "<Extensions><ns3:TPX><ns3:RunCadence>\(c / 2)</ns3:RunCadence></ns3:TPX></Extensions>"
                    }
                    x += "</Trackpoint>\n"
                }
                x += "</Track>"
            }
            x += "</Lap>\n"
        }
        if let n = notes, !n.isEmpty { x += "<Notes>\(escape(n))</Notes>\n" }
        x += "</Activity></Activities></TrainingCenterDatabase>\n"
        return x
    }
}
