import Foundation

/// Symbolic pace targets used in workout text. Resolved from the runner's VDOT at run start,
/// so every workout in the plan updates when fitness changes.
public enum PaceRef: String, Codable, CaseIterable {
    case E, M, H, T, I, R

    public var title: String {
        switch self {
        case .E: return "Easy"
        case .M: return "Marathon pace"
        case .H: return "Half-marathon pace"
        case .T: return "Tempo"
        case .I: return "Interval"
        case .R: return "Repetition"
        }
    }
}

/// The runner's fitness numbers. Everything personal (paces, zones) is derived from here.
public struct Profile: Codable, Equatable {
    /// Daniels VDOT, from a race or time trial.
    public var vdot: Double
    /// Lactate-threshold heart rate, from a 30-minute solo test.
    public var lthr: Int
    /// Top bpm of zones 1–4 (zone 5 is everything above). Editable; recomputed when LTHR changes.
    public var zoneTops: [Int]
    /// Treadmill distance / step-counter distance, learned from treadmill runs.
    public var treadmillFactor: Double

    /// Defaults: VDOT 40 (~1:51 half marathon) and LTHR 171, which puts the Zone 2 ceiling at 152.
    public init(vdot: Double = 40, lthr: Int = 171, zoneTops: [Int]? = nil, treadmillFactor: Double = 1) {
        self.vdot = vdot
        self.lthr = lthr
        self.zoneTops = zoneTops ?? Profile.zoneTops(lthr: lthr)
        self.treadmillFactor = treadmillFactor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = Profile()
        vdot = try c.decodeIfPresent(Double.self, forKey: .vdot) ?? base.vdot
        lthr = try c.decodeIfPresent(Int.self, forKey: .lthr) ?? base.lthr
        let tops = try c.decodeIfPresent([Int].self, forKey: .zoneTops) ?? Profile.zoneTops(lthr: lthr)
        zoneTops = Profile.validTops(tops) ? tops : Profile.zoneTops(lthr: lthr)
        treadmillFactor = try c.decodeIfPresent(Double.self, forKey: .treadmillFactor) ?? 1
    }

    /// Friel running zones as % of LTHR: Z1 < 85, Z2 85–89, Z3 90–94, Z4 95–99, Z5 100+.
    public static func zoneTops(lthr: Int) -> [Int] {
        [0.84, 0.89, 0.94, 0.99].map { Int((Double(lthr) * $0).rounded(.down)) }
    }

    public static func validTops(_ tops: [Int]) -> Bool {
        tops.count == 4 && zip(tops, tops.dropFirst()).allSatisfy { $0.0 < $0.1 } && tops[0] > 40 && tops[3] < 230
    }

    public mutating func setLTHR(_ value: Int) {
        lthr = value
        zoneTops = Profile.zoneTops(lthr: value)
    }

    /// Zone 1...5 for a heart rate.
    public func zone(of bpm: Int) -> Int { (zoneTops.firstIndex { bpm <= $0 } ?? 4) + 1 }

    public func range(zone z: Int) -> ClosedRange<Int> {
        let z = min(max(z, 1), 5)
        let lo = z == 1 ? 0 : zoneTops[z - 2] + 1
        let hi = z == 5 ? 250 : zoneTops[z - 1]
        return lo...hi
    }

    public func paceRange(_ ref: PaceRef) -> ClosedRange<Double> { VDOT.paceRange(ref, vdot: vdot) }
}

/// Daniels–Gilbert equations (published research math). Paces land within a few s/km of Daniels' tables.
public enum VDOT {
    /// Oxygen cost (ml/kg/min) of running at v metres per minute.
    static func vo2(_ v: Double) -> Double { -4.60 + 0.182258 * v + 0.000104 * v * v }

    /// Fraction of VO2max a runner can sustain for t minutes.
    static func fraction(_ t: Double) -> Double {
        0.8 + 0.1894393 * exp(-0.012778 * t) + 0.2989558 * exp(-0.1932605 * t)
    }

    /// VDOT from a race or all-out effort.
    public static func from(distance: Double, time: Double) -> Double {
        let t = time / 60
        return vo2(distance / t) / fraction(t)
    }

    /// Velocity (m/min) whose oxygen cost is `target`.
    static func velocity(vo2 target: Double) -> Double {
        let a = 0.000104, b = 0.182258, c = -4.60 - target
        return (-b + (b * b - 4 * a * c).squareRoot()) / (2 * a)
    }

    /// Pace (s/km) at a fraction of VDOT.
    public static func pace(vdot: Double, intensity: Double) -> Double { 60000 / velocity(vo2: vdot * intensity) }

    /// Predicted race time (s) for a distance, by bisection on `from`.
    public static func raceTime(vdot: Double, distance: Double) -> Double {
        var lo = 60.0, hi = 60.0 * 60 * 10
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            if from(distance: distance, time: mid) > vdot { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    /// Target pace range (faster...slower, s/km) for a symbolic pace.
    public static func paceRange(_ ref: PaceRef, vdot: Double) -> ClosedRange<Double> {
        switch ref {
        case .E: return pace(vdot: vdot, intensity: 0.74)...pace(vdot: vdot, intensity: 0.65)
        case .M:
            let p = raceTime(vdot: vdot, distance: 42195) / 42.195
            return (p - 5)...(p + 5)
        case .H:
            let p = raceTime(vdot: vdot, distance: 21097.5) / 21.0975
            return (p - 3)...(p + 3)
        case .T: return pace(vdot: vdot, intensity: 0.89)...pace(vdot: vdot, intensity: 0.86)
        case .I: return pace(vdot: vdot, intensity: 1.0)...pace(vdot: vdot, intensity: 0.97)
        case .R: return pace(vdot: vdot, intensity: 1.10)...pace(vdot: vdot, intensity: 1.05)
        }
    }
}
