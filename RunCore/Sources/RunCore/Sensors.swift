import Foundation

public struct HRMeasurement: Equatable {
    public var bpm: Int
    /// RR intervals in seconds.
    public var rr: [Double]
    /// nil when the sensor doesn't report skin contact.
    public var contact: Bool?
}

/// Bluetooth Heart Rate Measurement characteristic (0x2A37).
public enum HeartRateParser {
    public static func parse(_ b: [UInt8]) -> HRMeasurement? {
        guard b.count >= 2 else { return nil }
        let flags = b[0]
        var i: Int
        let bpm: Int
        if flags & 0x01 != 0 {
            guard b.count >= 3 else { return nil }
            bpm = Int(b[1]) | Int(b[2]) << 8
            i = 3
        } else {
            bpm = Int(b[1])
            i = 2
        }
        let contact: Bool? = flags & 0x04 != 0 ? (flags & 0x02 != 0) : nil
        if flags & 0x08 != 0 { i += 2 }  // energy expended, unused
        var rr: [Double] = []
        if flags & 0x10 != 0 {
            while i + 1 < b.count {
                rr.append(Double(Int(b[i]) | Int(b[i + 1]) << 8) / 1024)
                i += 2
            }
        }
        return HRMeasurement(bpm: bpm, rr: rr, contact: contact)
    }
}

func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
    let r = 6_371_000.0, rad = Double.pi / 180
    let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
    let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
    return 2 * r * atan2(a.squareRoot(), (1 - a).squareRoot())
}

/// Turns raw GPS fixes into distance: drops inaccurate fixes, jumps and standing-still jitter.
public struct GPSFilter {
    public var maxAccuracy = 20.0
    public var maxSpeed = 10.0  // m/s; faster than any runner means a GPS jump
    private var last: (lat: Double, lon: Double, t: Date)?
    private var rejectedJumps = 0

    public init() {}

    /// Metres to add, or nil if the fix was rejected.
    public mutating func add(lat: Double, lon: Double, accuracy: Double, speed: Double?, at t: Date) -> Double? {
        guard accuracy > 0, accuracy <= maxAccuracy else { return nil }
        guard let p = last else {
            last = (lat, lon, t)
            return 0
        }
        let dt = t.timeIntervalSince(p.t)
        guard dt > 0 else { return nil }
        let d = haversine(p.lat, p.lon, lat, lon)
        if d / dt > maxSpeed {
            rejectedJumps += 1
            // Three jumps in a row: the old anchor was the bad one, so start again from here.
            if rejectedJumps >= 3 {
                last = (lat, lon, t)
                rejectedJumps = 0
                return 0
            }
            return nil
        }
        rejectedJumps = 0
        last = (lat, lon, t)
        if let s = speed, s >= 0, s < 0.3 { return 0 }  // standing at a crossing
        return d
    }
}

/// Current pace from the last ~20 s of distance, which is far steadier than per-fix GPS speed.
public struct PaceWindow {
    public var window = 20.0
    private var points: [(t: Date, d: Double)] = []

    public init() {}

    public mutating func add(at t: Date, distance: Double) {
        points.append((t, distance))
        while let f = points.first, t.timeIntervalSince(f.t) > window { points.removeFirst() }
    }

    /// Seconds per km, nil when barely moving.
    public var pace: Double? {
        guard let f = points.first, let l = points.last else { return nil }
        let dd = l.d - f.d, dt = l.t.timeIntervalSince(f.t)
        guard dd > 5, dt >= 5 else { return nil }
        return dt / dd * 1000
    }

    public mutating func reset() { points.removeAll() }
}

/// Elevation gain with a 2 m dead band so barometer noise doesn't add up.
public struct ElevationGain: Equatable {
    public var threshold = 2.0
    public private(set) var gain = 0.0
    private var anchor: Double?

    public init() {}

    public mutating func add(_ altitude: Double) {
        guard let a = anchor else { anchor = altitude; return }
        if altitude - a >= threshold {
            gain += altitude - a
            anchor = altitude
        } else if a - altitude >= threshold {
            anchor = altitude
        }
    }
}
