import Foundation

public enum RunOutput: Equatable {
    /// `scheduled` = the band notification was pre-scheduled with iOS, so don't send it again live.
    case stepStarted(index: Int, scheduled: Bool)
    case finished(scheduled: Bool)
    case decision(AlertDecision)
    case fuel([Fuel], scheduled: Bool)
    /// Predictions changed (pause, resume, skip, distance step ended): replace the pre-scheduled notifications.
    case reschedule
}

public struct ScheduledMessage: Equatable {
    public var date: Date
    public var message: BandMessage
}

/// The whole run brain: events in, decisions out. The app feeds it sensor events and a 1 s tick;
/// tests and replays feed it recorded events. Same code, same answers.
public struct RunProcessor {
    public private(set) var metrics: LiveMetrics
    public private(set) var engine: WorkoutEngine
    public private(set) var policy: AlertPolicy
    public let profile: Profile
    public let config: AlertConfig
    /// true for replays: time-based notifications are sent live instead of being pre-scheduled.
    public let liveTimed: Bool
    public let fuelOn: Bool
    private var nextGel: Double?
    private var nextDrink: Double?
    private var lastNow: Date?

    public init(steps: [Step], mode: RunMode, profile: Profile, config: AlertConfig, liveTimed: Bool) {
        let s = mode == .treadmill ? Workout.forTreadmill(steps, profile: profile) : steps
        metrics = LiveMetrics(mode: mode, treadmillFactor: profile.treadmillFactor)
        engine = WorkoutEngine(steps: s)
        policy = AlertPolicy(config: config)
        self.profile = profile
        self.config = config
        self.liveTimed = liveTimed
        let est = Workout.estimate(s, profile: profile)
        fuelOn = est.hasOpen || est.seconds >= config.fuelMinRunMinutes * 60
        nextGel = config.gelEvery > 0 ? config.gelEvery * 60 : nil
        nextDrink = config.drinkEvery > 0 ? config.drinkEvery * 60 : nil
    }

    public mutating func handle(_ e: LogEvent) -> [RunOutput] {
        let now = max(e.t, lastNow ?? e.t)
        let wasStarted = metrics.started
        metrics.apply(e)
        var out: [RunOutput] = []
        switch e.k {
        case .start:
            if !wasStarted {
                out.append(.stepStarted(index: 0, scheduled: false))
                policy.noteSent(at: now)
                out.append(.reschedule)
            }
        case .skip:
            if metrics.running {
                let active = metrics.active(at: now)
                for ev in engine.skip(active: active, distance: metrics.distance) {
                    out.append(output(for: ev, scheduled: false))
                }
                policy.noteSent(at: now)
                out.append(.reschedule)
            }
        case .pause, .resume, .end:
            out.append(.reschedule)
        default:
            break
        }
        out += advance(now)
        return out
    }

    public mutating func tick(_ now: Date) -> [RunOutput] { advance(max(now, lastNow ?? now)) }

    private func output(for ev: EngineEvent, scheduled: Bool) -> RunOutput {
        switch ev {
        case .stepStarted(let i): return .stepStarted(index: i, scheduled: scheduled)
        case .finished: return .finished(scheduled: scheduled)
        }
    }

    private mutating func advance(_ now: Date) -> [RunOutput] {
        lastNow = now
        guard metrics.running else { return [] }
        let active = metrics.active(at: now)
        var out: [RunOutput] = []

        var previous = engine.index
        for ev in engine.update(active: active, distance: metrics.distance) {
            let endedTimeStep: Bool
            if case .time = engine.steps[previous].goal { endedTimeStep = true } else { endedTimeStep = false }
            out.append(output(for: ev, scheduled: endedTimeStep && !liveTimed))
            if !endedTimeStep { out.append(.reschedule) }
            policy.noteSent(at: now)
            previous = engine.index
        }

        if fuelOn {
            var items: [Fuel] = []
            if let g = nextGel, active >= g {
                items.append(.gel)
                var n = g
                while active >= n { n += config.gelEvery * 60 }
                nextGel = n
            }
            if let d = nextDrink, active >= d {
                items.append(.drink)
                var n = d
                while active >= n { n += config.drinkEvery * 60 }
                nextDrink = n
            }
            if !items.isEmpty {
                out.append(.fuel(items, scheduled: !liveTimed))
                policy.noteSent(at: now)
            }
        }

        let input = AlertPolicy.Input(
            now: now, stepIndex: engine.index, step: engine.current,
            stepElapsed: engine.stepElapsed(active: active),
            stepDistance: engine.stepDistance(distance: metrics.distance),
            stepProgress: engine.progress(active: active, distance: metrics.distance),
            hr: metrics.freshHR(at: now), hrAge: metrics.hrAge(at: now),
            outdoor: metrics.mode == .outdoor,
            nextBoundary: engine.timedBoundaries(active: active, now: now).first?.date)
        for d in policy.evaluate(input) { out.append(.decision(d)) }
        return out
    }

    /// Notifications to pre-schedule with iOS: every time-predictable step change and fuel reminder,
    /// merged when they fall within 20 s of each other so the band buzzes once.
    public func schedule(now: Date, formatter: MessageFormatter, horizon: Double = 4 * 3600, limit: Int = 60) -> [ScheduledMessage] {
        guard metrics.running, !liveTimed else { return [] }
        let active = metrics.active(at: now)
        var items: [ScheduledMessage] = []
        for b in engine.timedBoundaries(active: active, now: now) {
            let msg = b.index < engine.steps.count
                ? formatter.step(engine.steps[b.index])
                : formatter.finished(distance: metrics.distance, active: active + b.date.timeIntervalSince(now))
            items.append(ScheduledMessage(date: b.date, message: msg))
        }
        if fuelOn {
            var fuelTimes: [(Double, Fuel)] = []
            for (next, every, kind) in [(nextGel, config.gelEvery, Fuel.gel), (nextDrink, config.drinkEvery, Fuel.drink)] {
                guard var t = next, every > 0 else { continue }
                while t - active <= horizon {
                    fuelTimes.append((t, kind))
                    t += every * 60
                }
            }
            // Same-time gel + drink become one message.
            let grouped = Dictionary(grouping: fuelTimes, by: { $0.0 })
            for (t, group) in grouped {
                let kinds = group.map { $0.1 }.sorted { $0.rawValue > $1.rawValue }
                items.append(ScheduledMessage(date: now.addingTimeInterval(t - active), message: formatter.fuel(kinds)))
            }
        }
        items = items.filter { $0.date.timeIntervalSince(now) > 0.5 && $0.date.timeIntervalSince(now) <= horizon }
        items.sort { $0.date < $1.date }
        var merged: [ScheduledMessage] = []
        for item in items {
            if let last = merged.last, item.date.timeIntervalSince(last.date) < 20 {
                merged[merged.count - 1].message.body += " · \(item.message.title)"
            } else {
                merged.append(item)
            }
        }
        return Array(merged.prefix(limit))
    }

    public func snapshot(now: Date) -> LiveSnapshot {
        let active = metrics.active(at: now)
        let step = engine.current
        var remaining = Fmt.clock(engine.stepElapsed(active: active))
        if let s = engine.remainingSeconds(active: active) { remaining = "\(Fmt.clock(s)) left" }
        if let m = engine.remainingMetres(distance: metrics.distance) {
            remaining = m >= 1000 ? "\(Fmt.km(m)) km left" : "\(Int(m.rounded())) m left"
        }
        let hr = metrics.freshHR(at: now)
        let ceiling = step?.hrCeiling
        let next = engine.next.map { "Next: \($0.title) \($0.goalText)" }
            ?? (engine.isFinished ? nil : "Next: finish")
        return LiveSnapshot(
            stepTitle: step?.title ?? (engine.steps.isEmpty ? "Run" : "Workout done"),
            stepTarget: step?.targetText ?? "Keep going or end the run",
            stepRemaining: step == nil ? Fmt.clock(active) : remaining,
            stepProgress: engine.progress(active: active, distance: metrics.distance),
            nextStep: next,
            hr: hr,
            zone: hr.map { profile.zone(of: $0) },
            hrOverCeiling: hr != nil && ceiling != nil && hr! > ceiling!,
            pace: Fmt.pace(metrics.currentPace),
            avgPace: Fmt.pace(metrics.averagePace(at: now)),
            elapsed: Fmt.clock(active),
            distance: Fmt.km(metrics.distance),
            cadence: metrics.cadence.map { Int($0.rounded()) },
            paused: metrics.started && !metrics.running,
            finished: engine.isFinished,
            stepNumber: min(engine.index + 1, engine.steps.count),
            stepCount: engine.steps.count)
    }
}

/// Everything the live screen shows, already formatted. Views stay dumb and testable.
public struct LiveSnapshot: Equatable {
    public var stepTitle: String
    public var stepTarget: String
    public var stepRemaining: String
    public var stepProgress: Double?
    public var nextStep: String?
    public var hr: Int?
    public var zone: Int?
    public var hrOverCeiling: Bool
    public var pace: String
    public var avgPace: String
    public var elapsed: String
    public var distance: String
    public var cadence: Int?
    public var paused: Bool
    public var finished: Bool
    public var stepNumber: Int
    public var stepCount: Int

    public init(stepTitle: String, stepTarget: String, stepRemaining: String, stepProgress: Double?, nextStep: String?,
                hr: Int?, zone: Int?, hrOverCeiling: Bool, pace: String, avgPace: String, elapsed: String,
                distance: String, cadence: Int?, paused: Bool, finished: Bool, stepNumber: Int, stepCount: Int) {
        self.stepTitle = stepTitle; self.stepTarget = stepTarget; self.stepRemaining = stepRemaining
        self.stepProgress = stepProgress; self.nextStep = nextStep; self.hr = hr; self.zone = zone
        self.hrOverCeiling = hrOverCeiling; self.pace = pace; self.avgPace = avgPace; self.elapsed = elapsed
        self.distance = distance; self.cadence = cadence; self.paused = paused; self.finished = finished
        self.stepNumber = stepNumber; self.stepCount = stepCount
    }
}
