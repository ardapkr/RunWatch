import Foundation

/// Generates a realistic fake run (1 Hz heart rate, GPS, step counter) for a workout.
/// Used by tests and by the app's Lab screen to replay a workout at 10× with the band on your wrist.
public enum RunSimulator {
    public struct Options {
        /// Multiplies the target pace (0.95 = 5% faster than target).
        public var paceFactor = 1.0
        /// Extra bpm added from this active second onward, for 120 s (simulates drifting over the ceiling).
        public var hrSpikeAt: Double?
        public var hrSpikeBpm = 12
        /// Seconds to simulate for open-ended steps.
        public var openSeconds = 600.0
        /// Pause from this active second for 60 s.
        public var pauseAt: Double?
        public var seed: UInt64 = 42
        public init() {}
    }

    struct RNG {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func noise(_ amplitude: Double) -> Double { (next() * 2 - 1) * amplitude }
    }

    public static func events(steps: [Step], mode: RunMode, profile: Profile, start: Date,
                              options: Options = Options()) -> [LogEvent] {
        let flat = mode == .treadmill ? Workout.forTreadmill(steps, profile: profile) : steps
        var rng = RNG(state: options.seed)
        var engine = WorkoutEngine(steps: flat)
        var out: [LogEvent] = [LogEvent(.start, at: start)]
        var t = start
        var active = 0.0, distance = 0.0, stepsCount = 0.0, hr = 95.0
        var lat = 41.0
        let lon = 29.0
        var openLeft = options.openSeconds
        var paused = false
        let easy = profile.paceRange(.E)

        // Like a real runner, keep jogging a few seconds past the end so GPS-derived distance catches up.
        var tail = 5
        let jogOut = Step(kind: .recovery, goal: .open, paceRef: nil, pace: nil, hr: nil, paceAlerts: false,
                          rep: nil, label: "JOG", name: "Jog")
        while !engine.isFinished || tail > 0 {
            t = t.addingTimeInterval(1)
            if let p = options.pauseAt, !paused, active >= p, active < p + 1 {
                paused = true
                out.append(LogEvent(.pause, at: t))
                t = t.addingTimeInterval(60)
                out.append(LogEvent(.resume, at: t))
            }
            active += 1
            let step = engine.current ?? jogOut
            if engine.isFinished { tail -= 1 } else if case .open = step.goal {
                openLeft -= 1
                if openLeft <= 0 {
                    _ = engine.skip(active: active, distance: distance)
                    out.append(LogEvent(.skip, at: t))
                    openLeft = options.openSeconds
                    continue
                }
            }

            let basePace = step.pace.map { ($0.lowerBound + $0.upperBound) / 2 }
                ?? (step.kind == .recovery ? easy.upperBound + 30 : (easy.lowerBound + easy.upperBound) / 2)
            let pace = basePace * options.paceFactor
            let speed = 1000 / pace
            distance += speed
            lat += speed / 111_320

            let targetHR: Double
            if let ceiling = step.hrCeiling {
                targetHR = Double(ceiling) - 5
            } else {
                switch step.paceRef {
                case .I?, .R?: targetHR = Double(profile.zoneTops[3] + 4)
                case .T?, .H?: targetHR = Double(profile.zoneTops[2] + 3)
                case .M?: targetHR = Double(profile.zoneTops[1] + 3)
                default: targetHR = Double(step.kind == .recovery ? profile.zoneTops[0] : profile.zoneTops[1] - 4)
                }
            }
            hr += (targetHR - hr) / 25
            var bpm = hr + rng.noise(1.5)
            if let s = options.hrSpikeAt, active >= s, active < s + 120 { bpm += Double(options.hrSpikeBpm) }
            out.append(.heartRate(Int(bpm.rounded()), at: t))

            if mode == .outdoor {
                out.append(.fix(lat: lat + rng.noise(0.000005), lon: lon, accuracy: 5, speed: speed, elevation: 30, at: t))
            }
            let cadence = step.kind == .recovery ? 158.0 : 172.0
            stepsCount += cadence / 60
            if Int(active) % 3 == 0 {
                out.append(.pedometer(steps: Int(stepsCount), distance: distance, cadence: cadence, at: t))
                out.append(.altitude(sin(active / 300) * 8, at: t))
            }
            _ = engine.update(active: active, distance: distance)
        }
        out.append(LogEvent(.end, at: t.addingTimeInterval(1)))
        return out
    }
}
