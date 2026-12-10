import Foundation

public enum Alert: Equatable {
    case hrHigh(bpm: Int, ceiling: Int)
    case paceFast(pace: Double, target: ClosedRange<Double>)
    case paceSlow(pace: Double, target: ClosedRange<Double>)
    case hrLost
    case hrBack

    public var name: String {
        switch self {
        case .hrHigh: return "HR high"
        case .paceFast: return "Pace fast"
        case .paceSlow: return "Pace slow"
        case .hrLost: return "HR lost"
        case .hrBack: return "HR back"
        }
    }
}

public enum Fuel: String, Codable, Equatable {
    case gel, drink
}

/// Every alert setting. Defaults are tuned so the band buzzes only when it matters.
public struct AlertConfig: Codable, Equatable {
    public var hrAlerts = true
    public var paceAlerts = true
    /// HR must stay above the ceiling this long before an alert (ignores spikes).
    public var hrDwell = 15.0
    /// The breach only ends once HR is this far under the ceiling...
    public var hrRearmMargin = 3
    /// ...for this long.
    public var hrRearmDwell = 10.0
    /// Minimum gap between two HR alerts.
    public var hrRepeat = 120.0
    /// HR lags after a step change, so HR alerts stay quiet for the first part of each step.
    public var stepGrace = 60.0
    /// No HR/pace alerts this close to a scheduled step change.
    public var boundaryQuiet = 10.0
    /// Minimum gap between any two notifications (step changes and fuel excluded).
    public var globalGap = 8.0
    public var paceCheckDistance = 200.0
    public var paceTolerance = 0.03
    public var hrLostAfter = 30.0
    /// Minutes; 0 = off.
    public var gelEvery = 40.0
    public var drinkEvery = 20.0
    /// Fuel reminders only for runs expected to last at least this long (minutes).
    public var fuelMinRunMinutes = 60.0
    /// Use ▶ ▲ ■ in band text instead of plain ASCII (check your band renders them first).
    public var symbols = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AlertConfig()
        hrAlerts = try c.decodeIfPresent(Bool.self, forKey: .hrAlerts) ?? d.hrAlerts
        paceAlerts = try c.decodeIfPresent(Bool.self, forKey: .paceAlerts) ?? d.paceAlerts
        hrDwell = try c.decodeIfPresent(Double.self, forKey: .hrDwell) ?? d.hrDwell
        hrRearmMargin = try c.decodeIfPresent(Int.self, forKey: .hrRearmMargin) ?? d.hrRearmMargin
        hrRearmDwell = try c.decodeIfPresent(Double.self, forKey: .hrRearmDwell) ?? d.hrRearmDwell
        hrRepeat = try c.decodeIfPresent(Double.self, forKey: .hrRepeat) ?? d.hrRepeat
        stepGrace = try c.decodeIfPresent(Double.self, forKey: .stepGrace) ?? d.stepGrace
        boundaryQuiet = try c.decodeIfPresent(Double.self, forKey: .boundaryQuiet) ?? d.boundaryQuiet
        globalGap = try c.decodeIfPresent(Double.self, forKey: .globalGap) ?? d.globalGap
        paceCheckDistance = try c.decodeIfPresent(Double.self, forKey: .paceCheckDistance) ?? d.paceCheckDistance
        paceTolerance = try c.decodeIfPresent(Double.self, forKey: .paceTolerance) ?? d.paceTolerance
        hrLostAfter = try c.decodeIfPresent(Double.self, forKey: .hrLostAfter) ?? d.hrLostAfter
        gelEvery = try c.decodeIfPresent(Double.self, forKey: .gelEvery) ?? d.gelEvery
        drinkEvery = try c.decodeIfPresent(Double.self, forKey: .drinkEvery) ?? d.drinkEvery
        fuelMinRunMinutes = try c.decodeIfPresent(Double.self, forKey: .fuelMinRunMinutes) ?? d.fuelMinRunMinutes
        symbols = try c.decodeIfPresent(Bool.self, forKey: .symbols) ?? d.symbols
    }
}

public struct AlertDecision: Equatable {
    public var alert: Alert
    public var sent: Bool
    /// Why it was held back (nil when sent).
    public var reason: String?
}

/// Decides which HR/pace/signal alerts reach the band. Stateful, deterministic, no timers.
public struct AlertPolicy {
    public var config: AlertConfig
    private var lastSent: Date?
    private var aboveSince: Date?
    private var belowSince: Date?
    private var lastHRAlert: Date?
    private var paceStep = -1
    private var paceChecks = 0
    private var hadHR = false
    private var lostSent = false

    public init(config: AlertConfig) { self.config = config }

    public struct Input {
        public var now: Date
        public var stepIndex: Int
        public var step: Step?
        public var stepElapsed: Double
        public var stepDistance: Double
        public var stepProgress: Double?
        public var hr: Int?
        public var hrAge: Double
        public var outdoor: Bool
        public var nextBoundary: Date?

        public init(now: Date, stepIndex: Int, step: Step?, stepElapsed: Double, stepDistance: Double,
                    stepProgress: Double?, hr: Int?, hrAge: Double, outdoor: Bool, nextBoundary: Date?) {
            self.now = now; self.stepIndex = stepIndex; self.step = step; self.stepElapsed = stepElapsed
            self.stepDistance = stepDistance; self.stepProgress = stepProgress; self.hr = hr; self.hrAge = hrAge
            self.outdoor = outdoor; self.nextBoundary = nextBoundary
        }
    }

    /// Step changes and fuel reminders count towards the global gap too.
    public mutating func noteSent(at t: Date) { lastSent = t }

    public mutating func evaluate(_ x: Input) -> [AlertDecision] {
        var out: [AlertDecision] = []

        // Signal lost / back.
        if x.hrAge <= 5 {
            if lostSent {
                let d = emit(.hrBack, now: x.now, quiet: nil)
                if d.sent { lostSent = false }
                out.append(d)
            }
            hadHR = true
        } else if hadHR && !lostSent && x.hrAge >= config.hrLostAfter {
            let d = emit(.hrLost, now: x.now, quiet: nil)
            if d.sent { lostSent = true }
            out.append(d)
        }

        // Heart-rate ceiling with dwell, hysteresis and repeat gap.
        if config.hrAlerts, let ceiling = x.step?.hrCeiling, let bpm = x.hr {
            if bpm > ceiling {
                belowSince = nil
                let since = aboveSince ?? x.now
                aboveSince = since
                let dwellOK = x.now.timeIntervalSince(since) >= config.hrDwell
                let gapOK = lastHRAlert.map { x.now.timeIntervalSince($0) >= config.hrRepeat } ?? true
                if dwellOK && gapOK {
                    let d = emit(.hrHigh(bpm: bpm, ceiling: ceiling), now: x.now, quiet: quietReason(x))
                    if d.sent { lastHRAlert = x.now }
                    out.append(d)
                }
            } else if bpm <= ceiling - config.hrRearmMargin {
                let since = belowSince ?? x.now
                belowSince = since
                if x.now.timeIntervalSince(since) >= config.hrRearmDwell { aboveSince = nil }
            } else {
                belowSince = nil  // hovering just under the ceiling still counts as elevated
            }
        } else {
            aboveSince = nil
            belowSince = nil
        }

        // Pace nudges: lap pace (since the rep started), once after ~200 m and once at halfway.
        if config.paceAlerts, x.outdoor, let step = x.step, step.paceAlerts, let target = step.pace {
            if paceStep != x.stepIndex {
                paceStep = x.stepIndex
                paceChecks = 0
            }
            var due = false
            if paceChecks == 0, x.stepDistance >= config.paceCheckDistance, (x.stepProgress ?? 0) < 0.8 {
                due = true
            } else if paceChecks == 0, (x.stepProgress ?? 0) >= 0.8 {
                paceChecks = 2  // short rep: too late to be useful
            } else if paceChecks == 1, let p = x.stepProgress, p >= 0.5 {
                due = true
            }
            if due, x.stepDistance > 50 {
                paceChecks += 1
                let lap = x.stepElapsed / x.stepDistance * 1000
                if lap < target.lowerBound * (1 - config.paceTolerance) {
                    out.append(emit(.paceFast(pace: lap, target: target), now: x.now, quiet: nil))
                } else if lap > target.upperBound * (1 + config.paceTolerance) {
                    out.append(emit(.paceSlow(pace: lap, target: target), now: x.now, quiet: nil))
                }
            }
        }
        return out
    }

    private func quietReason(_ x: Input) -> String? {
        if x.stepElapsed < config.stepGrace { return "first \(Int(config.stepGrace))s of a step" }
        if let b = x.nextBoundary, abs(b.timeIntervalSince(x.now)) < config.boundaryQuiet { return "step change due" }
        return nil
    }

    private mutating func emit(_ a: Alert, now: Date, quiet: String?) -> AlertDecision {
        if let q = quiet { return AlertDecision(alert: a, sent: false, reason: q) }
        if let l = lastSent, now.timeIntervalSince(l) < config.globalGap {
            return AlertDecision(alert: a, sent: false, reason: "less than \(Int(config.globalGap))s since last buzz")
        }
        lastSent = now
        return AlertDecision(alert: a, sent: true, reason: nil)
    }
}

/// Title + body as they appear on the band. Short on purpose: the band shows about two short lines.
public struct BandMessage: Equatable {
    public var title: String
    public var body: String
    public init(title: String, body: String) { self.title = title; self.body = body }
}

public struct MessageFormatter {
    public var symbols: Bool
    public init(symbols: Bool) { self.symbols = symbols }

    public func step(_ s: Step) -> BandMessage {
        let rep = s.rep.map { " \($0)" } ?? ""
        let target = s.targetText
        return BandMessage(title: "\(symbols ? "▶ " : "> ")\(s.label)\(rep) \(s.goalText)",
                           body: target.isEmpty ? s.name : target)
    }

    public func finished(distance: Double, active: Double) -> BandMessage {
        BandMessage(title: symbols ? "■ DONE" : "DONE", body: "\(Fmt.km(distance)) km · \(Fmt.clock(active))")
    }

    public func alert(_ a: Alert) -> BandMessage {
        switch a {
        case .hrHigh(let bpm, let ceiling):
            return BandMessage(title: "\(symbols ? "▲ " : "")HR \(bpm) > \(ceiling)", body: "Ease off")
        case .paceFast(let p, let t):
            return BandMessage(title: "FAST \(Fmt.pace(p))", body: "Target \(Fmt.paceRange(t))")
        case .paceSlow(let p, let t):
            return BandMessage(title: "SLOW \(Fmt.pace(p))", body: "Target \(Fmt.paceRange(t))")
        case .hrLost:
            return BandMessage(title: "HR LOST", body: "Check band HR broadcast")
        case .hrBack:
            return BandMessage(title: "HR OK", body: "Heart rate back")
        }
    }

    public func fuel(_ items: [Fuel]) -> BandMessage {
        let text = items.map { $0 == .gel ? "GEL" : "DRINK" }.joined(separator: " + ")
        return BandMessage(title: symbols ? "💧 \(text)" : text, body: "Fuel reminder")
    }

    public func control(_ text: String) -> BandMessage { BandMessage(title: text, body: "RunWatch") }
}
