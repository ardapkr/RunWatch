import Foundation
import Observation
import RunCore

struct StartRequest: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var text: String
    var planDayID: String?
}

/// App-wide state: settings, plan, run history and the services. Views read it from the environment.
@Observable
final class AppModel {
    static let shared = AppModel()
    static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    var profile: Profile { didSet { Persist.save(profile, "profile") } }
    var alerts: AlertConfig { didSet { Persist.save(alerts, "alerts") } }
    var customWorkouts: [SavedWorkout] { didSet { Persist.save(customWorkouts, "workouts") } }
    var plan: TrainingPlan { didSet { Persist.save(plan, "plan") } }
    var planStart: Date? { didSet { UserDefaults.standard.set(planStart, forKey: "planStart") } }
    var completed: Set<String> { didSet { UserDefaults.standard.set(Array(completed), forKey: "completed") } }
    var defaultMode: RunMode { didSet { UserDefaults.standard.set(defaultMode.rawValue, forKey: "mode") } }
    /// Last choice on the pre-run screen. Default: the band stays linked to Huawei Health and shows alerts.
    var liveHeartRate: Bool { didSet { UserDefaults.standard.set(liveHeartRate, forKey: "liveHR") } }

    var runs: [RunMeta] = []
    var pendingStart: StartRequest?
    var summaryToShow: RunMeta?
    var unfinished: RunMeta?
    var lastError: String?

    let store: RunStore
    let band = HeartRateMonitor()
    let location = LocationTracker()
    let motion = MotionTracker()
    let notifier = Notifier()
    let strava = Strava()
    let session: RunSession

    init(store: RunStore = RunStore(), loadSettings: Bool = true) {
        self.store = store
        profile = (loadSettings ? Persist.load("profile", as: Profile.self) : nil) ?? Profile()
        alerts = (loadSettings ? Persist.load("alerts", as: AlertConfig.self) : nil) ?? AlertConfig()
        customWorkouts = (loadSettings ? Persist.load("workouts", as: [SavedWorkout].self) : nil) ?? []
        plan = (loadSettings ? Persist.load("plan", as: TrainingPlan.self) : nil) ?? DefaultPlan.halfMarathon
        planStart = loadSettings ? UserDefaults.standard.object(forKey: "planStart") as? Date : nil
        completed = Set(loadSettings ? (UserDefaults.standard.stringArray(forKey: "completed") ?? []) : [])
        defaultMode = RunMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .outdoor
        liveHeartRate = loadSettings && UserDefaults.standard.bool(forKey: "liveHR")
        session = RunSession(band: band, location: location, motion: motion, notifier: notifier, store: store)
        session.onRunSaved = { [weak self] meta in self?.runSaved(meta) }
    }

    /// Called once at app launch (not in tests).
    func launch() {
        notifier.activate()
        // Band alerts are the core feature: ask on first launch, not only from the pre-run screen (no-op once answered).
        notifier.requestAuthorization()
        // No Bluetooth at launch: a connection to the band would pull it away from Huawei Health (and its alerts).
        reloadRuns()
        if !session.isActive, let open = runs.first(where: { $0.end == nil }) { unfinished = open }
    }

    func reloadRuns() { runs = store.list() }

    // MARK: Plan

    var sessions: [PlanSession] {
        guard let start = planStart else { return [] }
        return plan.sessions(startingWeekOf: start)
    }

    func todaySession(_ now: Date = Date()) -> PlanSession? {
        sessions.first { Calendar.current.isDate($0.date, inSameDayAs: now) }
    }

    func nextSession(_ now: Date = Date()) -> PlanSession? {
        let today = Calendar.current.startOfDay(for: now)
        return sessions.first { $0.date > today && !completed.contains($0.id) }
    }

    var fatigueAdvice: Advice? {
        let easy = runs.compactMap { r -> (date: Date, metersPerBeat: Double)? in
            guard let mpb = r.summary?.z2MetersPerBeat, !Coach.isQuality(r.workoutText) else { return nil }
            return (date: r.start, metersPerBeat: mpb)
        }
        return Coach.fatigueAdvice(easyRuns: easy, todayWorkout: todaySession()?.workout)
    }

    var predictedHalf: String { Fmt.clock(VDOT.raceTime(vdot: profile.vdot, distance: 21097.5)) }

    // MARK: Runs

    func start(_ request: StartRequest, mode: RunMode, liveHeartRate live: Bool) {
        do {
            try session.start(name: request.name, text: request.text, planDayID: request.planDayID, mode: mode,
                              liveHeartRate: live, profile: profile, alerts: alerts)
            defaultMode = mode
            liveHeartRate = live
            pendingStart = nil
            reloadRuns()
        } catch {
            lastError = "\(error)"
        }
    }

    private func runSaved(_ meta: RunMeta) {
        if let day = meta.planDayID, (meta.summary?.activeTime ?? 0) >= 300 { completed.insert(day) }
        reloadRuns()
        summaryToShow = meta
    }

    func resumeUnfinished() {
        guard let m = unfinished else { return }
        unfinished = nil
        session.resume(m, alerts: alerts)
    }

    func saveUnfinished() {
        guard let m = unfinished else { return }
        unfinished = nil
        let saved = RunSession.finishUnfinished(m, store: store)
        runSaved(saved)
    }

    func discardUnfinished() {
        guard let m = unfinished else { return }
        unfinished = nil
        store.delete(m.id)
        reloadRuns()
    }

    /// Fills a run that has no heart rate of its own with samples recorded by the band (via Apple Health).
    @discardableResult
    func addHeartRate(_ samples: [(t: Date, bpm: Int)], to meta: RunMeta) throws -> RunMeta {
        let merged = HeartRateImport.merge(store.events(meta.id), with: HeartRateImport.densify(samples))
        try store.replaceLog(meta.id, with: merged)
        var m = meta
        RunSession.analyze(&m, store: store)
        update(m)
        return m
    }

    /// Pulls heart rate for a finished run from Apple Health. Returns what to tell the user.
    func importHeartRate(_ meta: RunMeta) async -> String {
        guard let end = meta.end else { return "This run hasn't finished." }
        do {
            let samples = try await HealthImport.heartRate(from: meta.start, to: end)
            let m = try addHeartRate(samples, to: meta)
            guard let avg = m.summary?.avgHR else { return "Apple Health had heart rate, but none during this run." }
            return "Heart rate added from your band: average \(avg) bpm. Zones and laps are updated."
        } catch {
            return error.localizedDescription
        }
    }

    func update(_ meta: RunMeta) {
        try? store.save(meta)
        reloadRuns()
    }

    func delete(_ meta: RunMeta) {
        store.delete(meta.id)
        reloadRuns()
    }

    /// Saves treadmill numbers, re-analyses with the real distance and learns the step-counter correction.
    func setTreadmill(_ entry: TreadmillEntry, for meta: RunMeta) {
        var m = meta
        m.treadmill = entry
        RunSession.analyze(&m, store: store)
        if let km = entry.distanceKm, let raw = m.summary?.rawPedometerDistance {
            profile.treadmillFactor = Coach.treadmillFactor(old: profile.treadmillFactor, enteredKm: km, pedometerMetres: raw)
        }
        update(m)
    }

    func tcx(for meta: RunMeta) -> URL? {
        let steps = (try? WorkoutParser.parse(meta.workoutText, profile: meta.profile)) ?? []
        let events = store.events(meta.id)
        var scale = 1.0
        if let km = meta.treadmill?.distanceKm, km > 0 {
            let plain = RunAnalysis.analyze(events: events, steps: steps, mode: meta.mode, profile: meta.profile).summary
            if plain.distance > 100 { scale = km * 1000 / plain.distance }
        }
        let result = RunAnalysis.analyze(events: events, steps: steps, mode: meta.mode, profile: meta.profile, distanceScale: scale)
        var notes = "\(meta.workoutName): \(meta.workoutText)"
        if let t = meta.treadmill {
            notes += " · Treadmill"
            if let s = t.speedKmh { notes += " \(Fmt.decimal(s, places: 1)) km/h" }
            if let i = t.inclinePercent { notes += " \(Fmt.decimal(i, places: 1))% incline" }
        }
        let xml = TCXWriter.make(start: meta.start, summary: result.summary, points: result.points, notes: notes)
        let url = store.tcxURL(meta.id, name: meta.workoutName)
        do {
            try Data(xml.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            lastError = "Couldn't write TCX: \(error.localizedDescription)"
            return nil
        }
    }

    /// Uses a finished run as a 5K/10K time trial: new VDOT, so every pace in the plan updates.
    func applyTimeTrial(_ meta: RunMeta) -> Double? {
        guard let s = meta.summary, let v = FitnessTests.vdot(from: s), (20...85).contains(v) else { return nil }
        profile.vdot = (v * 10).rounded() / 10
        return profile.vdot
    }

    /// Uses a finished run as the 30-minute threshold test: new LTHR and zones.
    func applyThresholdTest(_ meta: RunMeta) -> Int? {
        let steps = (try? WorkoutParser.parse(meta.workoutText, profile: meta.profile)) ?? []
        let r = RunAnalysis.analyze(events: store.events(meta.id), steps: steps, mode: meta.mode, profile: meta.profile)
        guard let lthr = FitnessTests.lthr(summary: r.summary, points: r.points), (120...210).contains(lthr) else { return nil }
        profile.setLTHR(lthr)
        return lthr
    }

    func simulatedEvents(for text: String, mode: RunMode) -> [LogEvent]? {
        guard let steps = try? WorkoutParser.parse(text, profile: profile) else { return nil }
        var o = RunSimulator.Options()
        o.hrSpikeAt = 240
        o.openSeconds = 300
        return RunSimulator.events(steps: steps, mode: mode, profile: profile, start: Date(), options: o)
    }
}
