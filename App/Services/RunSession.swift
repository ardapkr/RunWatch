import AudioToolbox
import CoreLocation
import Foundation
import Observation
import RunCore

struct DecisionRecord: Identifiable, Equatable {
    let id = UUID()
    let time: Date
    let text: String
    let sent: Bool
}

/// The live run: wires sensors → log file → RunProcessor → band notifications.
/// All logic lives in RunCore's RunProcessor; this class only does I/O.
@Observable
final class RunSession {
    enum Phase { case idle, active }

    var phase: Phase = .idle
    var snapshot: LiveSnapshot?
    var isReplay = false
    var workoutName = ""
    var runID: String?
    var decisions: [DecisionRecord] = []
    /// Live heart-rate run: the band broadcasts and can't show alerts, so the phone vibrates instead.
    private(set) var liveHeartRate = false

    @ObservationIgnored private var processor: RunProcessor?
    @ObservationIgnored private var writer: RunLogWriter?
    @ObservationIgnored private var meta: RunMeta?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var replayTask: Task<Void, Never>?
    @ObservationIgnored private var formatter = MessageFormatter(symbols: false)
    @ObservationIgnored var onRunSaved: ((RunMeta) -> Void)?

    let band: HeartRateMonitor
    let location: LocationTracker
    let motion: MotionTracker
    let notifier: Notifier
    let store: RunStore

    init(band: HeartRateMonitor, location: LocationTracker, motion: MotionTracker, notifier: Notifier, store: RunStore) {
        self.band = band
        self.location = location
        self.motion = motion
        self.notifier = notifier
        self.store = store
    }

    var isActive: Bool { phase == .active }

    // MARK: Start / stop

    func start(name: String, text: String, planDayID: String?, mode: RunMode, liveHeartRate live: Bool,
               profile: Profile, alerts: AlertConfig) throws {
        guard phase == .idle else { return }
        let steps = try WorkoutParser.parse(text, profile: profile)
        let now = Date()
        var m = RunMeta(id: RunMeta.makeID(now), start: now, mode: mode, workoutName: name, workoutText: text,
                        planDayID: planDayID, profile: profile)
        m.liveHeartRate = live
        try store.create(m)
        writer = try RunLogWriter(url: store.logURL(m.id))
        // Live HR runs keep the app awake (Bluetooth + GPS) and vibrate the phone, so step changes are sent live;
        // otherwise they're pre-scheduled with iOS and reach the band even if RunWatch gets suspended.
        processor = RunProcessor(steps: steps, mode: mode, profile: profile, config: alerts, liveTimed: live)
        liveHeartRate = live
        formatter = MessageFormatter(symbols: alerts.symbols)
        meta = m
        runID = m.id
        workoutName = name
        isReplay = false
        decisions = []
        notifier.clearDelivered()
        startSensors(mode: mode, from: now, live: live)
        phase = .active
        ingest(LogEvent(.start, at: now))
        startTimer()
    }

    /// Picks up a run that was interrupted (app killed, phone restarted) by replaying its log.
    func resume(_ m: RunMeta, alerts: AlertConfig) {
        guard phase == .idle, let steps = try? WorkoutParser.parse(m.workoutText, profile: m.profile) else { return }
        let live = m.liveHeartRate ?? true
        var p = RunProcessor(steps: steps, mode: m.mode, profile: m.profile, config: alerts, liveTimed: live)
        for e in store.events(m.id) where e.k != .step && e.k != .alert { _ = p.handle(e) }
        processor = p
        writer = try? RunLogWriter(url: store.logURL(m.id))
        formatter = MessageFormatter(symbols: alerts.symbols)
        meta = m
        runID = m.id
        workoutName = m.workoutName
        isReplay = false
        liveHeartRate = live
        startSensors(mode: m.mode, from: m.start, live: live)
        phase = .active
        reschedule(now: Date())
        startTimer()
        tick()
    }

    func pause() { control(.pause, message: "PAUSED") }
    func resumeRun() { control(.resume, message: "RESUMED") }
    func skip() { control(.skip, message: nil) }

    var isPaused: Bool { snapshot?.paused ?? false }

    private func control(_ k: LogEvent.Kind, message: String?) {
        guard phase == .active else { return }
        ingest(LogEvent(k, at: Date()))
        // Confirm on the band, useful when controlling via Siri with the phone in the belt.
        if let text = message, !isReplay { buzz(formatter.control(text), at: Date()) }
        refreshSnapshot()
    }

    /// Ends the run, analyses it and saves the summary. Returns the saved record.
    @discardableResult
    func end() -> RunMeta? {
        guard phase == .active else { return nil }
        if isReplay {
            stopReplay()
            return nil
        }
        let now = Date()
        ingest(LogEvent(.end, at: now))
        stopEverything()
        guard var m = meta else { return nil }
        m.end = now
        RunSession.analyze(&m, store: store)
        try? store.save(m)
        meta = nil
        processor = nil
        onRunSaved?(m)
        return m
    }

    /// Saves an interrupted run as it is, ending it at its last recorded event.
    static func finishUnfinished(_ meta: RunMeta, store: RunStore) -> RunMeta {
        var m = meta
        let events = store.events(m.id)
        let end = events.last?.t ?? m.start
        if events.last?.k != .end, let w = try? RunLogWriter(url: store.logURL(m.id)) {
            try? w.append(LogEvent(.end, at: end))
            w.close()
        }
        m.end = end
        analyze(&m, store: store)
        try? store.save(m)
        return m
    }

    /// (Re)computes the summary from the log, honouring a typed-in treadmill distance.
    static func analyze(_ m: inout RunMeta, store: RunStore) {
        let steps = (try? WorkoutParser.parse(m.workoutText, profile: m.profile)) ?? []
        let events = store.events(m.id)
        var result = RunAnalysis.analyze(events: events, steps: steps, mode: m.mode, profile: m.profile)
        if let km = m.treadmill?.distanceKm, km > 0, result.summary.distance > 100 {
            let scale = km * 1000 / result.summary.distance
            result = RunAnalysis.analyze(events: events, steps: steps, mode: m.mode, profile: m.profile, distanceScale: scale)
        }
        m.summary = result.summary
    }

    private func stopEverything() {
        timer?.invalidate()
        timer = nil
        band.onPacket = nil
        band.stop()  // hand the band back to Huawei Health
        location.onFix = nil
        location.stop()
        motion.stop()
        notifier.cancelSchedule()
        writer?.close()
        writer = nil
        phase = .idle
        snapshot = nil
        runID = nil
    }

    // MARK: Replay (Lab): plays a recorded or simulated run through the same pipeline, buzzing the band for real.

    func startReplay(events: [LogEvent], name: String, text: String, mode: RunMode, profile: Profile,
                     alerts: AlertConfig, speed: Double) {
        guard phase == .idle, let steps = try? WorkoutParser.parse(text, profile: profile), let first = events.first else { return }
        processor = RunProcessor(steps: steps, mode: mode, profile: profile, config: alerts, liveTimed: true)
        formatter = MessageFormatter(symbols: alerts.symbols)
        workoutName = "Replay · \(name)"
        isReplay = true
        liveHeartRate = false
        decisions = []
        phase = .active
        // Coarse GPS keeps RunWatch running when you lock the phone to test the band in the background.
        location.start(mode: .treadmill)
        let offset = Date().timeIntervalSince(first.t)
        replayTask = Task { @MainActor [weak self] in
            var last = first.t
            for e in events where e.k != .step && e.k != .alert {
                let gap = e.t.timeIntervalSince(last)
                if gap > 0 { try? await Task.sleep(nanoseconds: UInt64(gap / speed * 1_000_000_000)) }
                if Task.isCancelled { return }
                var shifted = e
                shifted.t = e.t.addingTimeInterval(offset)
                self?.ingest(shifted)
                self?.refreshSnapshot(at: shifted.t)
                last = e.t
            }
            self?.stopReplay()
        }
    }

    private func stopReplay() {
        replayTask?.cancel()
        replayTask = nil
        location.stop()
        processor = nil
        isReplay = false
        phase = .idle
        snapshot = nil
    }

    // MARK: Pipeline

    private func startSensors(mode: RunMode, from start: Date, live: Bool) {
        if live {
            band.onPacket = { [weak self] bytes, t in
                guard let m = HeartRateParser.parse(bytes), m.bpm > 0 else { return }
                self?.ingest(.heartRate(m.bpm, rr: m.rr, at: t))
            }
            band.activate()
        }
        location.onFix = { [weak self] l in
            guard mode == .outdoor else { return }  // treadmill: GPS only keeps the app alive
            self?.ingest(.fix(lat: l.coordinate.latitude, lon: l.coordinate.longitude, accuracy: l.horizontalAccuracy,
                              speed: l.speed >= 0 ? l.speed : nil,
                              elevation: l.verticalAccuracy > 0 ? l.altitude : nil, at: l.timestamp))
        }
        motion.onSteps = { [weak self] e in self?.ingest(e) }
        motion.onAltitude = { [weak self] e in if mode == .outdoor { self?.ingest(e) } }
        location.start(mode: mode)
        motion.start(from: start)
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard !isReplay, var p = processor else { return }
        let now = Date()
        let outputs = p.tick(now)
        processor = p
        perform(outputs, at: now)
        snapshot = p.snapshot(now: now)
    }

    private func refreshSnapshot(at now: Date = Date()) {
        if let p = processor { snapshot = p.snapshot(now: now) }
    }

    private func write(_ e: LogEvent) {
        guard !isReplay else { return }
        try? writer?.append(e)
    }

    private func ingest(_ e: LogEvent) {
        guard var p = processor else { return }
        write(e)
        let outputs = p.handle(e)
        processor = p
        perform(outputs, at: e.t)
    }

    private func perform(_ outputs: [RunOutput], at t: Date) {
        guard let p = processor else { return }
        var needsSchedule = false
        for o in outputs {
            switch o {
            case .stepStarted(let i, let scheduled):
                let step = p.engine.steps[i]
                write(.marker(.step, index: i, text: step.title, at: t))
                if !scheduled { buzz(formatter.step(step), at: t) }
                record("Step \(i + 1): \(step.title)", at: t, sent: true, scheduled: scheduled)
            case .finished(let scheduled):
                write(.marker(.step, index: p.engine.steps.count, text: "After workout", at: t))
                if !scheduled { buzz(formatter.finished(distance: p.metrics.distance, active: p.metrics.active(at: t)), at: t) }
                record("Workout finished", at: t, sent: true, scheduled: scheduled)
            case .fuel(let items, let scheduled):
                if !scheduled { buzz(formatter.fuel(items), at: t) }
                record(formatter.fuel(items).title, at: t, sent: true, scheduled: scheduled)
            case .decision(let d):
                let msg = formatter.alert(d.alert)
                if d.sent {
                    buzz(msg, at: t)
                    write(.marker(.alert, text: msg.title, at: t))
                }
                record(d.sent ? msg.title : "\(d.alert.name) held: \(d.reason ?? "")", at: t, sent: d.sent, scheduled: false)
            case .reschedule:
                needsSchedule = true
            }
        }
        if needsSchedule { reschedule(now: t) }
    }

    private func buzz(_ m: BandMessage, at t: Date) {
        notifier.send(m)
        if liveHeartRate && !isReplay { PhoneBuzz.now() }
    }

    private func reschedule(now: Date) {
        guard !isReplay, let p = processor else { return }
        if p.metrics.running {
            notifier.replaceSchedule(p.schedule(now: now, formatter: formatter), now: now)
        } else {
            notifier.cancelSchedule()
        }
    }

    private func record(_ text: String, at t: Date, sent: Bool, scheduled: Bool) {
        // Held alerts repeat every second while the condition lasts; keep one line per 10 s.
        if !sent, let last = decisions.first, !last.sent, last.text == text, t.timeIntervalSince(last.time) < 10 { return }
        let line = scheduled ? "\(text) (pre-scheduled)" : text
        decisions.insert(DecisionRecord(time: t, text: line, sent: sent), at: 0)
        if decisions.count > 200 { decisions.removeLast(decisions.count - 200) }
    }
}

/// Vibrates the phone itself, for runs where the band is busy broadcasting and can't show alerts.
/// Vibration only: no sound and no audio session, so Spotify is untouched.
enum PhoneBuzz {
    static func now() {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        // A second pulse so it's noticeable through a running belt.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
    }
}
