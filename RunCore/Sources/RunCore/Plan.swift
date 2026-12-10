import Foundation

public struct PlanDay: Codable, Equatable {
    /// 1 = Monday ... 7 = Sunday.
    public var day: Int
    public var title: String
    public var workout: String
}

public struct PlanWeek: Codable, Equatable {
    public var focus: String
    public var days: [PlanDay]
}

/// A plan is plain JSON with workouts written in workout text using symbolic paces (E, T, H...),
/// so it adapts automatically when VDOT or zones change.
public struct TrainingPlan: Codable, Equatable {
    public var name: String
    public var weeks: [PlanWeek]

    public static func decode(_ data: Data) throws -> TrainingPlan { try JSONDecoder().decode(TrainingPlan.self, from: data) }
}

public struct PlanSession: Equatable, Identifiable {
    public var id: String       // "w3d2"
    public var week: Int        // 1-based
    public var focus: String
    public var date: Date
    public var title: String
    public var workout: String
}

extension TrainingPlan {
    /// Monday of the week containing `date`.
    public static func monday(of date: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: start)  // 1 = Sunday
        let fromMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -fromMonday, to: start) ?? start
    }

    public func sessions(startingWeekOf start: Date, calendar: Calendar = .current) -> [PlanSession] {
        let monday = TrainingPlan.monday(of: start, calendar: calendar)
        var out: [PlanSession] = []
        for (w, week) in weeks.enumerated() {
            for d in week.days {
                let offset = w * 7 + (min(max(d.day, 1), 7) - 1)
                guard let date = calendar.date(byAdding: .day, value: offset, to: monday) else { continue }
                out.append(PlanSession(id: "w\(w + 1)d\(d.day)", week: w + 1, focus: week.focus, date: date,
                                       title: d.title, workout: d.workout))
            }
        }
        return out.sorted { $0.date < $1.date }
    }

    /// Every workout that fails to parse, as "id: message". Empty means the plan is valid.
    public func problems(profile: Profile = Profile()) -> [String] {
        var out: [String] = []
        for (w, week) in weeks.enumerated() {
            for d in week.days {
                do { _ = try WorkoutParser.parse(d.workout, profile: profile) } catch {
                    out.append("w\(w + 1)d\(d.day): \(error)")
                }
            }
        }
        return out
    }
}

public struct Advice: Equatable {
    public var title: String
    public var reason: String
    public var replacement: String?
}

/// A few transparent coaching rules. Each one says why it fired.
public enum Coach {
    static let qualityTokens: Set<String> = ["m", "h", "t", "i", "r"]

    /// Does the workout contain anything harder than easy running?
    public static func isQuality(_ workout: String) -> Bool {
        workout.lowercased().split(whereSeparator: { " ,/()".contains($0) }).contains { qualityTokens.contains(String($0)) }
    }

    /// Easy runs costing clearly more heartbeats per metre than your recent normal, twice in a row,
    /// usually mean fatigue, heat or a cold coming. Then today's hard session becomes easy.
    public static func fatigueAdvice(easyRuns: [(date: Date, metersPerBeat: Double)], todayWorkout: String?) -> Advice? {
        guard let today = todayWorkout, isQuality(today) else { return nil }
        let runs = easyRuns.sorted { $0.date < $1.date }
        guard runs.count >= 5 else { return nil }
        let recent = runs.suffix(2)
        guard let firstRecent = recent.first?.date else { return nil }
        let windowStart = firstRecent.addingTimeInterval(-21 * 86400)
        let baseline = runs.dropLast(2).filter { $0.date >= windowStart }.map { $0.metersPerBeat }.sorted()
        guard baseline.count >= 3 else { return nil }
        let median = baseline[baseline.count / 2]
        let drops = recent.map { 1 - $0.metersPerBeat / median }
        guard drops.allSatisfy({ $0 >= 0.04 }) else { return nil }
        let pct = Int((drops.reduce(0, +) / Double(drops.count) * 100).rounded())
        return Advice(title: "Make today easy",
                      reason: "Your last two easy runs took about \(pct)% more heartbeats per km than your 3-week normal. That usually means fatigue, heat or a cold coming on.",
                      replacement: "40min E")
    }

    /// Learn the treadmill correction from a run where you typed the real distance (smoothed with the old value).
    public static func treadmillFactor(old: Double, enteredKm: Double, pedometerMetres: Double) -> Double {
        guard pedometerMetres > 500, enteredKm > 0 else { return old }
        let fresh = enteredKm * 1000 / pedometerMetres
        guard (0.5...2.0).contains(fresh) else { return old }
        return (old + fresh) / 2
    }
}

public struct SavedWorkout: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var text: String
    public init(id: String = UUID().uuidString, name: String, text: String) {
        self.id = id; self.name = name; self.text = text
    }
}

public enum Presets {
    public static let workouts: [SavedWorkout] = [
        SavedWorkout(id: "p-easy", name: "Easy run (Z2 cap)", text: "open E"),
        SavedWorkout(id: "p-free", name: "Free run", text: "open"),
        SavedWorkout(id: "p-easy40", name: "Easy 40 min", text: "40min E"),
        SavedWorkout(id: "p-long", name: "Long run 16 km", text: "16k E"),
        SavedWorkout(id: "p-tempo", name: "Tempo 20 min", text: "15min wu E, 20min T, 10min cd E"),
        SavedWorkout(id: "p-cruise", name: "Cruise intervals", text: "15min wu E, 3x(8min T / 2min jog), 10min cd E"),
        SavedWorkout(id: "p-800", name: "6 × 800 m", text: "15min wu E, 6x(800m I / 400m jog), 10min cd E"),
        SavedWorkout(id: "p-hmp", name: "Half-marathon pace 3 × 3 km", text: "15min wu E, 3x(3k H / 3min jog), 10min cd E"),
        SavedWorkout(id: "p-strides", name: "Easy + strides", text: "30min E, 6x(20s R / 60s jog), 5min E"),
        SavedWorkout(id: "p-fartlek", name: "Treadmill fartlek", text: "10min wu E, 8x(1min I / 1min jog), 10min cd E"),
        SavedWorkout(id: "p-tt", name: "5K time trial (sets paces)", text: "15min wu E, 5k, 10min cd E"),
        SavedWorkout(id: "p-lthr", name: "30-min threshold test (sets zones)", text: "15min wu E, 30min, 10min cd E"),
    ]
}

public enum DefaultPlan {
    public static var halfMarathon: TrainingPlan {
        // The JSON below is compile-time constant and covered by tests, so this force-try cannot fail at runtime.
        try! TrainingPlan.decode(Data(json.utf8))
    }

    public static let json = """
    {"name": "Half marathon · 18 weeks", "weeks": [
    {"focus": "Base", "days": [
      {"day": 2, "title": "5K time trial (sets your paces)", "workout": "15min wu E, 5k, 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "35min E"},
      {"day": 7, "title": "Long run", "workout": "8k E"}]},
    {"focus": "Base", "days": [
      {"day": 2, "title": "Easy + strides", "workout": "30min E, 4x(20s R / 60s jog), 5min E"},
      {"day": 4, "title": "30-min threshold test (sets your zones)", "workout": "15min wu E, 30min, 10min cd E"},
      {"day": 6, "title": "Optional easy", "workout": "25min E"},
      {"day": 7, "title": "Long run", "workout": "9k E"}]},
    {"focus": "Base", "days": [
      {"day": 2, "title": "Fartlek", "workout": "10min wu E, 6x(1min I / 2min jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "40min E"},
      {"day": 6, "title": "Optional easy", "workout": "30min E"},
      {"day": 7, "title": "Long run", "workout": "10k E"}]},
    {"focus": "Base · recovery week", "days": [
      {"day": 2, "title": "Easy + strides", "workout": "35min E, 6x(20s R / 60s jog)"},
      {"day": 4, "title": "Easy", "workout": "30min E"},
      {"day": 7, "title": "Long run", "workout": "8k E"}]},
    {"focus": "Base", "days": [
      {"day": 2, "title": "Threshold reps", "workout": "15min wu E, 3x(5min T / 2min jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "40min E"},
      {"day": 6, "title": "Optional easy", "workout": "30min E"},
      {"day": 7, "title": "Long run", "workout": "11k E"}]},
    {"focus": "Base", "days": [
      {"day": 2, "title": "400 m reps", "workout": "15min wu E, 8x(400m R / 400m jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "45min E"},
      {"day": 6, "title": "Optional easy", "workout": "30min E"},
      {"day": 7, "title": "Long run", "workout": "12k E"}]},
    {"focus": "Build", "days": [
      {"day": 2, "title": "Threshold 2 × 10 min", "workout": "15min wu E, 2x(10min T / 3min jog), 10min cd E"},
      {"day": 4, "title": "Easy + strides", "workout": "45min E, 6x(20s R / 60s jog)"},
      {"day": 6, "title": "Optional easy", "workout": "30min E"},
      {"day": 7, "title": "Long run", "workout": "13k E"}]},
    {"focus": "Build · recovery week", "days": [
      {"day": 2, "title": "5 × 800 m", "workout": "15min wu E, 5x(800m I / 400m jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "35min E"},
      {"day": 7, "title": "Long run", "workout": "10k E"}]},
    {"focus": "Build", "days": [
      {"day": 2, "title": "Tempo 20 min", "workout": "15min wu E, 20min T, 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "45min E"},
      {"day": 6, "title": "Optional easy", "workout": "35min E"},
      {"day": 7, "title": "Long run", "workout": "14k E"}]},
    {"focus": "Build", "days": [
      {"day": 2, "title": "5 × 1 km", "workout": "15min wu E, 5x(1k I / 400m jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "40min E"},
      {"day": 6, "title": "Optional easy", "workout": "30min E"},
      {"day": 7, "title": "10K tune-up race (updates paces)", "workout": "15min wu E, 10k, 10min cd E"}]},
    {"focus": "Build", "days": [
      {"day": 2, "title": "Half-marathon pace 3 × 2 km", "workout": "15min wu E, 3x(2k H / 3min jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "50min E"},
      {"day": 6, "title": "Optional easy", "workout": "35min E"},
      {"day": 7, "title": "Long run", "workout": "15k E"}]},
    {"focus": "Build · recovery week", "days": [
      {"day": 2, "title": "Cruise intervals", "workout": "15min wu E, 3x(8min T / 2min jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "40min E"},
      {"day": 7, "title": "Long run", "workout": "12k E"}]},
    {"focus": "Race specific", "days": [
      {"day": 2, "title": "6 × 1 km", "workout": "15min wu E, 6x(1k I / 400m jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "50min E"},
      {"day": 6, "title": "Optional easy", "workout": "35min E"},
      {"day": 7, "title": "Long run", "workout": "16k E"}]},
    {"focus": "Race specific", "days": [
      {"day": 2, "title": "Half-marathon pace 2 × 4 km", "workout": "15min wu E, 2x(4k H / 4min jog), 10min cd E"},
      {"day": 4, "title": "Easy + strides", "workout": "50min E, 6x(20s R / 60s jog)"},
      {"day": 6, "title": "Optional easy", "workout": "35min E"},
      {"day": 7, "title": "Long run with fast finish", "workout": "13k E, 4k H"}]},
    {"focus": "Race specific · peak", "days": [
      {"day": 2, "title": "Tempo 25 min", "workout": "15min wu E, 25min T, 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "50min E"},
      {"day": 6, "title": "Optional easy", "workout": "40min E"},
      {"day": 7, "title": "Longest run", "workout": "19k E"}]},
    {"focus": "Race specific", "days": [
      {"day": 2, "title": "Half-marathon pace 3 × 3 km", "workout": "15min wu E, 3x(3k H / 3min jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "45min E"},
      {"day": 6, "title": "Optional easy", "workout": "35min E"},
      {"day": 7, "title": "Long run with fast finish", "workout": "14k E, 3k H"}]},
    {"focus": "Taper", "days": [
      {"day": 2, "title": "Threshold 4 × 1 km", "workout": "15min wu E, 4x(1k T / 2min jog), 10min cd E"},
      {"day": 4, "title": "Easy", "workout": "40min E"},
      {"day": 7, "title": "Long run", "workout": "12k E"}]},
    {"focus": "Race week", "days": [
      {"day": 2, "title": "Sharpener", "workout": "10min wu E, 3x(1k H / 2min jog), 10min cd E"},
      {"day": 4, "title": "Easy + strides", "workout": "25min E, 4x(20s R / 60s jog)"},
      {"day": 6, "title": "Optional shakeout", "workout": "20min E"},
      {"day": 7, "title": "RACE DAY · half marathon", "workout": "21.1k H"}]}
    ]}
    """
}
