import Foundation

public enum RunMode: String, Codable, CaseIterable {
    case outdoor, treadmill
}

public enum Goal: Equatable {
    case time(Double)       // seconds
    case distance(Double)   // metres
    case open               // until you press Skip / End
}

public enum StepKind: String, Codable {
    case warmup, work, recovery, cooldown
}

/// One flat workout step with targets already resolved against the profile.
public struct Step: Equatable {
    public var kind: StepKind
    public var goal: Goal
    public var paceRef: PaceRef?
    /// Seconds per km, faster...slower.
    public var pace: ClosedRange<Double>?
    public var hr: ClosedRange<Int>?
    /// Pace nudges only make sense for quality work, not easy running.
    public var paceAlerts: Bool
    /// "3/6" inside a repeat block.
    public var rep: String?
    /// Short label for the band: "WU", "I", "JOG", "T".
    public var label: String
    /// Long name for the phone: "Interval", "Warm-up".
    public var name: String

    public var title: String { rep.map { "\(name) \($0)" } ?? name }

    public var goalText: String {
        switch goal {
        case .time(let s): return Fmt.durationShort(s)
        case .distance(let m): return Fmt.distanceShort(m)
        case .open: return "open"
        }
    }

    /// Ceiling used for heart-rate alerts (nil when the step has no upper limit).
    public var hrCeiling: Int? { hr.flatMap { $0.upperBound < 250 ? $0.upperBound : nil } }

    public var targetText: String {
        var parts: [String] = []
        if let p = pace { parts.append("\(Fmt.paceRange(p))/km") }
        if let h = hr {
            if h.lowerBound == 0 { parts.append("HR≤\(h.upperBound)") }
            else if h.upperBound >= 250 { parts.append("HR≥\(h.lowerBound)") }
            else { parts.append("HR \(h.lowerBound)-\(h.upperBound)") }
        }
        return parts.joined(separator: " · ")
    }

    /// Expected duration; distance steps use the middle of the target pace (or a jog/easy pace).
    public func estimatedSeconds(profile: Profile) -> Double? {
        switch goal {
        case .time(let s): return s
        case .open: return nil
        case .distance(let m):
            let easy = profile.paceRange(.E)
            let p = pace.map { ($0.lowerBound + $0.upperBound) / 2 }
                ?? (kind == .recovery ? easy.upperBound + 30 : (easy.lowerBound + easy.upperBound) / 2)
            return m / 1000 * p
        }
    }
}

public enum Workout {
    /// Total expected seconds (open steps count as 0) and whether any step is open-ended.
    public static func estimate(_ steps: [Step], profile: Profile) -> (seconds: Double, hasOpen: Bool) {
        var total = 0.0, open = false
        for s in steps {
            if let e = s.estimatedSeconds(profile: profile) { total += e } else { open = true }
        }
        return (total, open)
    }

    /// Treadmill runs have no reliable distance, so distance steps become time steps at target pace.
    public static func forTreadmill(_ steps: [Step], profile: Profile) -> [Step] {
        steps.map { s in
            guard case .distance = s.goal, let secs = s.estimatedSeconds(profile: profile) else { return s }
            var t = s
            t.goal = .time(secs.rounded())
            return t
        }
    }
}

public struct WorkoutParseError: Error, Equatable, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

/// Workout text, e.g. `15min wu E, 6x(800m I / 400m jog), 10min cd E`.
///
/// Amounts: `90s`, `10min`, `1h`, `800m`, `5k`, `1.5km`, `open`.
/// Pace: `E M H T I R` (from VDOT) or `@4:30-4:40` / `@4:30`. Heart rate: `Z1`–`Z5`, `<152`, `hr140-152`.
/// Kind: `wu`, `cd`, `jog`/`rest`/`walk`. Repeats: `6x(... / ...)` or `6x400m R`. `E` implies a Zone 2 ceiling.
public enum WorkoutParser {
    indirect enum Node {
        case step([String])
        case repeatBlock(Int, [Node])
    }

    struct Cursor {
        let c: [Character]
        var i = 0
        init(_ c: [Character]) { self.c = c }
        var peek: Character? { i < c.count ? c[i] : nil }
        mutating func skipSpaces() { while let ch = peek, ch.isWhitespace { i += 1 } }
        mutating func readInt() -> Int? {
            var value = 0, any = false
            while let ch = peek, ch.isASCII, let d = ch.wholeNumberValue {
                value = value * 10 + d
                any = true
                i += 1
            }
            return any ? value : nil
        }
    }

    static func fail(_ message: String) -> WorkoutParseError { WorkoutParseError(message: message) }

    public static func parse(_ text: String, profile: Profile) throws -> [Step] {
        let cleaned = text.lowercased().replacingOccurrences(of: "/km", with: "")
        var cursor = Cursor(Array(cleaned))
        let nodes = try parseList(&cursor, closing: nil)
        var out: [Step] = []
        try flatten(nodes, profile: profile, rep: nil, into: &out)
        if out.isEmpty { throw fail("The workout is empty") }
        return out
    }

    static func parseList(_ s: inout Cursor, closing: Character?) throws -> [Node] {
        var nodes: [Node] = []
        while true {
            nodes.append(try parseElement(&s))
            s.skipSpaces()
            guard let ch = s.peek else {
                if closing != nil { throw fail("Missing \")\"") }
                return nodes
            }
            if ch == "," || ch == "/" {
                s.i += 1
                s.skipSpaces()
                // Allow a trailing separator.
                if s.peek == nil && closing == nil { return nodes }
                if let close = closing, s.peek == close { return nodes }
                continue
            }
            if let close = closing, ch == close { return nodes }
            throw fail("Unexpected \"\(ch)\"")
        }
    }

    static func parseElement(_ s: inout Cursor) throws -> Node {
        s.skipSpaces()
        let start = s.i
        if let n = s.readInt() {
            s.skipSpaces()
            if s.peek == "x" {
                s.i += 1
                s.skipSpaces()
                guard (1...100).contains(n) else { throw fail("Repeat count must be 1–100") }
                if s.peek == "(" {
                    s.i += 1
                    let inner = try parseList(&s, closing: ")")
                    s.i += 1  // ")"
                    return .repeatBlock(n, inner)
                }
                return .repeatBlock(n, [try parseStep(&s)])
            }
        }
        s.i = start
        return try parseStep(&s)
    }

    static func parseStep(_ s: inout Cursor) throws -> Node {
        var text = ""
        while let ch = s.peek, ch != ",", ch != "/", ch != ")", ch != "(" {
            text.append(ch)
            s.i += 1
        }
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.isEmpty { throw fail(s.peek == "(" ? "Use \"3x(...)\" for repeats" : "Empty step") }
        return .step(tokens)
    }

    static func flatten(_ nodes: [Node], profile: Profile, rep: String?, into out: inout [Step]) throws {
        for node in nodes {
            switch node {
            case .step(let tokens):
                var step = try makeStep(tokens, profile: profile)
                step.rep = rep
                out.append(step)
            case .repeatBlock(let n, let inner):
                for k in 1...n {
                    try flatten(inner, profile: profile, rep: rep ?? "\(k)/\(n)", into: &out)
                }
            }
            if out.count > 400 { throw fail("Too many steps (max 400)") }
        }
    }

    static let unitWords: Set<String> = ["s", "sec", "min", "h", "m", "k", "km", "mi"]

    static func makeStep(_ raw: [String], profile: Profile) throws -> Step {
        // Merge "10 min" into "10min".
        var tokens: [String] = []
        var idx = 0
        while idx < raw.count {
            if idx + 1 < raw.count, Double(raw[idx]) != nil, unitWords.contains(raw[idx + 1]) {
                tokens.append(raw[idx] + raw[idx + 1])
                idx += 2
            } else {
                tokens.append(raw[idx])
                idx += 1
            }
        }
        let original = raw.joined(separator: " ")
        var goal: Goal?
        var kind = StepKind.work
        var recoveryWord: String?
        var paceRef: PaceRef?
        var pace: ClosedRange<Double>?
        var hr: ClosedRange<Int>?
        var zoneLabel: String?

        for t in tokens {
            if let first = t.first, first.isNumber || first == "." {
                if goal != nil { throw fail("Two amounts in \"\(original)\"") }
                goal = try amount(t)
            } else if t.count == 1, let ref = PaceRef(rawValue: t.uppercased()) {
                paceRef = ref
                pace = profile.paceRange(ref)
            } else if t.count == 2, t.hasPrefix("z"), let z = Int(String(t.dropFirst())), (1...5).contains(z) {
                hr = profile.range(zone: z)
                zoneLabel = "Z\(z)"
            } else if t.hasPrefix("@") {
                pace = try explicitPace(String(t.dropFirst()))
            } else if t.hasPrefix("hr<") || t.hasPrefix("<") {
                let ceiling = try bpm(String(t.drop(while: { $0 != "<" }).dropFirst()))
                hr = 0...ceiling
            } else if t.hasPrefix("hr") {
                let parts = t.dropFirst(2).split(separator: "-").map(String.init)
                guard parts.count == 2 else { throw fail("Heart rate range looks like hr140-152, not \"\(t)\"") }
                let a = try bpm(parts[0]), b = try bpm(parts[1])
                hr = min(a, b)...max(a, b)
            } else if ["wu", "warmup", "warm-up"].contains(t) {
                kind = .warmup
            } else if ["cd", "cooldown", "cool-down"].contains(t) {
                kind = .cooldown
            } else if ["jog", "rest", "walk", "rec", "recovery"].contains(t) {
                kind = .recovery
                recoveryWord = t == "rec" ? "recovery" : t
            } else if ["open", "lap"].contains(t) {
                if goal != nil { throw fail("Two amounts in \"\(original)\"") }
                goal = .open
            } else {
                throw fail("I don't understand \"\(t)\" in \"\(original)\"")
            }
        }
        guard let g = goal else {
            throw fail("\"\(original)\" needs an amount like 10min, 800m, 5k or \"open\"")
        }
        if hr == nil, paceRef == .E, let z2 = profile.zoneTops.dropFirst().first {
            hr = 0...z2  // easy running means staying under the Zone 2 ceiling
        }

        let label: String, name: String
        switch kind {
        case .warmup: label = "WU"; name = "Warm-up"
        case .cooldown: label = "CD"; name = "Cool-down"
        case .recovery:
            let w = recoveryWord ?? "jog"
            label = w.uppercased()
            name = w.prefix(1).uppercased() + w.dropFirst()
        case .work:
            label = paceRef?.rawValue ?? zoneLabel ?? "RUN"
            name = paceRef?.title ?? (zoneLabel.map { "Run \($0)" } ?? "Run")
        }
        return Step(kind: kind, goal: g, paceRef: paceRef, pace: pace, hr: hr,
                    paceAlerts: pace != nil && paceRef != .E && kind == .work,
                    rep: nil, label: label, name: name)
    }

    static func amount(_ t: String) throws -> Goal {
        let number = t.prefix { $0.isNumber || $0 == "." }
        let unit = String(t.dropFirst(number.count))
        guard let v = Double(number), v > 0 else { throw fail("Bad amount \"\(t)\"") }
        switch unit {
        case "s", "sec": return .time(v)
        case "min": return .time(v * 60)
        case "h": return .time(v * 3600)
        case "m": return .distance(v)
        case "k", "km": return .distance(v * 1000)
        case "mi": return .distance(v * 1609.344)
        default: throw fail("Unknown unit in \"\(t)\": use s, min, h, m, k")
        }
    }

    static func explicitPace(_ s: String) throws -> ClosedRange<Double> {
        let secs = try s.split(separator: "-").map { try mmss(String($0)) }
        switch secs.count {
        case 1: return (secs[0] - 5)...(secs[0] + 5)
        case 2: return min(secs[0], secs[1])...max(secs[0], secs[1])
        default: throw fail("Pace looks like @4:30 or @4:30-4:40, not \"@\(s)\"")
        }
    }

    static func mmss(_ s: String) throws -> Double {
        let p = s.split(separator: ":")
        guard p.count == 2, let m = Int(p[0]), let sec = Int(p[1]), (0..<60).contains(sec), m > 0 else {
            throw fail("Pace looks like 4:30, not \"\(s)\"")
        }
        return Double(m * 60 + sec)
    }

    static func bpm(_ s: String) throws -> Int {
        guard let v = Int(s), (40...230).contains(v) else { throw fail("Heart rate must be 40–230, not \"\(s)\"") }
        return v
    }
}
