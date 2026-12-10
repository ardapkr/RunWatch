import Foundation

/// Live numbers derived from the event stream. Used during the run, on replay, and for post-run analysis,
/// so the phone, the tests and the summary always agree.
public struct LiveMetrics {
    public let mode: RunMode
    public let treadmillFactor: Double
    public private(set) var running = false
    public private(set) var started = false
    public private(set) var startDate: Date?
    private var accumulated = 0.0
    private var runningSince: Date?

    /// Metres while running (GPS outdoors, calibrated step counter on the treadmill).
    public private(set) var distance = 0.0
    public private(set) var rawPedometerDistance = 0.0
    public private(set) var hr: Int?
    public private(set) var hrTime: Date?
    /// Steps per minute.
    public private(set) var cadence: Double?
    public private(set) var elevation = ElevationGain()
    public private(set) var gpsAccuracy: Double?
    public private(set) var lastFix: (lat: Double, lon: Double, ele: Double?)?

    private var gps = GPSFilter()
    private var paceWindow = PaceWindow()
    private var lastPedometerDistance: Double?

    public init(mode: RunMode, treadmillFactor: Double = 1) {
        self.mode = mode
        self.treadmillFactor = treadmillFactor
    }

    /// Running time, excluding pauses.
    public func active(at now: Date) -> Double {
        accumulated + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    public var currentPace: Double? { paceWindow.pace }

    public func averagePace(at now: Date) -> Double? { distance > 50 ? active(at: now) / distance * 1000 : nil }

    public func hrAge(at now: Date) -> Double { hrTime.map { now.timeIntervalSince($0) } ?? .infinity }

    /// Heart rate if it is fresh (≤ 5 s old).
    public func freshHR(at now: Date) -> Int? { hrAge(at: now) <= 5 ? hr : nil }

    /// Applies an event. Returns true when it was a GPS fix that got accepted (a track point with position).
    @discardableResult
    public mutating func apply(_ e: LogEvent) -> Bool {
        switch e.k {
        case .start:
            if !started {
                started = true
                startDate = e.t
                running = true
                runningSince = e.t
            }
        case .resume:
            if started && !running {
                running = true
                runningSince = e.t
                paceWindow.reset()
            }
        case .pause, .end:
            if running, let since = runningSince {
                accumulated += max(0, e.t.timeIntervalSince(since))
                runningSince = nil
                running = false
                paceWindow.reset()
            }
        case .hr:
            if let b = e.hr, b > 0 {
                hr = b
                hrTime = e.t
            }
        case .gps:
            gpsAccuracy = e.acc
            guard mode == .outdoor, let lat = e.lat, let lon = e.lon, let acc = e.acc,
                  let d = gps.add(lat: lat, lon: lon, accuracy: acc, speed: e.spd, at: e.t) else { return false }
            if running {
                distance += d
                paceWindow.add(at: e.t, distance: distance)
            }
            lastFix = (lat, lon, e.ele)
            return true
        case .steps:
            if let c = e.cad { cadence = c }
            if let p = e.pdist {
                let inc = max(0, p - (lastPedometerDistance ?? p))
                lastPedometerDistance = p
                if running {
                    rawPedometerDistance += inc
                    if mode == .treadmill {
                        distance += inc * treadmillFactor
                        paceWindow.add(at: e.t, distance: distance)
                    }
                }
            }
        case .alt:
            if let a = e.alt, mode == .outdoor { elevation.add(a) }
        case .skip, .step, .alert, .note:
            break
        }
        return false
    }
}
