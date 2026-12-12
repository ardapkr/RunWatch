import RunCore
import SwiftUI
import XCTest
@testable import RunWatch

/// Fixture data: simulated runs recorded through the same pipeline the app uses (log + step markers + analysis).
@MainActor
enum Fixture {
    static let model: AppModel = make()

    static func make() -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID().uuidString)", isDirectory: true)
        let m = AppModel(store: RunStore(root: root), loadSettings: false)
        m.profile = Profile(vdot: 44, lthr: 172)
        m.planStart = Calendar.current.date(byAdding: .day, value: -24, to: Date())
        let runs: [(String, String, Int, Double)] = [
            ("Easy", "45min E", 13, 1.03), ("Intervals", "15min wu E, 5x(1k I / 400m jog), 10min cd E", 11, 1),
            ("Easy", "45min E", 9, 1.01), ("Tempo", "15min wu E, 20min T, 10min cd E", 6, 1),
            ("Easy", "45min E", 4, 0.99), ("Intervals 6×800m", "15min wu E, 6x(800m I / 400m jog), 10min cd E", 2, 1),
        ]
        for r in runs { _ = try? record(m, name: r.0, text: r.1, daysAgo: r.2, pace: r.3) }
        m.reloadRuns()
        return m
    }

    @discardableResult
    static func record(_ m: AppModel, name: String, text: String, daysAgo: Int, mode: RunMode = .outdoor,
                       pace: Double = 1) throws -> RunMeta {
        let start = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!.addingTimeInterval(-3 * 3600)
        let steps = try WorkoutParser.parse(text, profile: m.profile)
        var o = RunSimulator.Options()
        o.paceFactor = pace
        o.seed = UInt64(daysAgo + 1)
        let events = RunSimulator.events(steps: steps, mode: mode, profile: m.profile, start: start, options: o)
        var meta = RunMeta(id: RunMeta.makeID(start), start: start, mode: mode, workoutName: name, workoutText: text,
                           profile: m.profile)
        try m.store.create(meta)
        let w = try RunLogWriter(url: m.store.logURL(meta.id))
        var p = RunProcessor(steps: steps, mode: mode, profile: m.profile, config: AlertConfig(), liveTimed: true)
        for e in events {
            try w.append(e)
            for out in p.handle(e) {
                switch out {
                case .stepStarted(let i, _): try w.append(.marker(.step, index: i, text: p.engine.steps[i].title, at: e.t))
                case .finished: try w.append(.marker(.step, index: p.engine.steps.count, text: "After workout", at: e.t))
                default: break
                }
            }
        }
        w.close()
        meta.end = events.last?.t
        RunSession.analyze(&meta, store: m.store)
        try m.store.save(meta)
        return meta
    }

    /// The live screen 2.5 minutes into the first 800 m rep.
    static func liveSnapshot() throws -> LiveSnapshot {
        let steps = try WorkoutParser.parse("15min wu E, 6x(800m I / 400m jog), 10min cd E", profile: model.profile)
        let start = Date()
        var o = RunSimulator.Options()
        o.hrSpikeAt = 15 * 60 + 100
        let events = RunSimulator.events(steps: steps, mode: .outdoor, profile: model.profile, start: start, options: o)
        var p = RunProcessor(steps: steps, mode: .outdoor, profile: model.profile, config: AlertConfig(), liveTimed: true)
        var last = start
        for e in events where e.t <= start.addingTimeInterval(15 * 60 + 150) {
            _ = p.handle(e)
            last = e.t
        }
        return p.snapshot(now: last)
    }
}

final class ScreenshotTests: XCTestCase {
    @MainActor
    private func snap<V: View>(_ name: String, _ view: V) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.rootViewController = UIHostingController(
            rootView: view.environment(Fixture.model).preferredColorScheme(.dark).tint(.green))
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 5_000, "\(name) rendered blank")
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("\(name).png"))
        }
    }

    @MainActor private var intervals: RunMeta? { Fixture.model.runs.first { $0.workoutName.hasPrefix("Intervals 6") } }

    @MainActor func test01Today() throws { try snap("01-today", TodayView()) }

    @MainActor func test02PreRun() throws {
        try snap("02-prerun", PreRunView(request: StartRequest(name: "Intervals 6×800m",
                                                               text: "15min wu E, 6x(800m I / 400m jog), 10min cd E")))
    }

    @MainActor func test03Live() throws {
        try snap("03-live", LiveRunView(snapshot: try Fixture.liveSnapshot(), title: "Intervals 6×800m"))
    }

    @MainActor func test04Summary() throws {
        let run = try XCTUnwrap(intervals)
        XCTAssertGreaterThan(run.summary?.laps.count ?? 0, 10, "laps come from the logged step markers")
        try snap("04-summary", NavigationStack { SummaryView(meta: run) })
    }

    @MainActor func test05History() throws { try snap("05-history", HistoryView()) }
    @MainActor func test06Plan() throws { try snap("06-plan", PlanView()) }
    @MainActor func test07Workouts() throws { try snap("07-workouts", WorkoutsView()) }

    @MainActor func test08Editor() throws {
        try snap("08-editor", WorkoutEditor(workout: SavedWorkout(name: "Hill reps", text: "15min wu E, 8x(90s I / 2min jog), 10min cd E")))
    }

    @MainActor func test09Settings() throws { try snap("09-settings", SettingsView()) }
    @MainActor func test10Lab() throws { try snap("10-lab", NavigationStack { LabView() }) }
}

/// The app-side glue that RunCore's tests can't reach: TCX export, fitness tests, unfinished-run recovery.
final class AppModelTests: XCTestCase {
    @MainActor
    private func freshModel() -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("model-\(UUID().uuidString)", isDirectory: true)
        return AppModel(store: RunStore(root: root), loadSettings: false)
    }

    @MainActor func testTCXExportHasLapsAndHeartRate() throws {
        let m = freshModel()
        let run = try Fixture.record(m, name: "Tempo", text: "10min wu E, 15min T, 5min cd E", daysAgo: 1)
        let url = try XCTUnwrap(m.tcx(for: run))
        let xml = try String(contentsOf: url, encoding: .utf8)
        XCTAssertGreaterThanOrEqual(xml.components(separatedBy: "<Lap ").count - 1, 3, "warm-up, tempo, cool-down (+ the few seconds after)")
        XCTAssertTrue(xml.contains("<HeartRateBpm>"))
        XCTAssertTrue(xml.contains("<Position>"))
    }

    @MainActor func testTimeTrialUpdatesVDOT() throws {
        let m = freshModel()
        m.profile = Profile(vdot: 40)
        let run = try Fixture.record(m, name: "5K time trial", text: "10min wu E, 5k @4:40, 5min cd E", daysAgo: 1)
        let v = try XCTUnwrap(m.applyTimeTrial(run))
        XCTAssertEqual(v, 42, accuracy: 3, "a 5K at about 4:40/km is roughly VDOT 42")
    }

    /// A "band buzzes" run has no heart rate of its own; the band's samples from Apple Health fill it in.
    @MainActor func testHeartRateFromAppleHealthFillsARunWithout() throws {
        let m = freshModel()
        var run = try Fixture.record(m, name: "Tempo", text: "10min wu E, 15min T, 5min cd E", daysAgo: 1)
        let events = m.store.events(run.id)
        let samples = events.filter { $0.k == .hr }.enumerated().filter { $0.offset % 10 == 0 }.map { (t: $0.element.t, bpm: $0.element.hr!) }
        try m.store.replaceLog(run.id, with: events.filter { $0.k != .hr })
        RunSession.analyze(&run, store: m.store)
        XCTAssertNil(run.summary?.avgHR)

        let filled = try m.addHeartRate(samples, to: run)
        XCTAssertNotNil(filled.summary?.avgHR)
        XCTAssertNotNil(filled.summary?.laps[1].avgHR, "the tempo lap gets its own heart rate")
        XCTAssertEqual(m.store.load(run.id)?.summary?.avgHR, filled.summary?.avgHR, "saved to disk")
        XCTAssertEqual(m.store.events(run.id).filter { $0.k == .step }.count, events.filter { $0.k == .step }.count, "lap markers kept")
    }

    @MainActor func testUnfinishedRunIsSavedAtItsLastEvent() throws {
        let m = freshModel()
        let start = Date().addingTimeInterval(-3600)
        let meta = RunMeta(id: RunMeta.makeID(start), start: start, mode: .outdoor, workoutName: "Easy", workoutText: "open E",
                           profile: m.profile)
        try m.store.create(meta)
        let w = try RunLogWriter(url: m.store.logURL(meta.id))
        try w.append(LogEvent(.start, at: start))
        for s in stride(from: 1.0, through: 600, by: 1) { try w.append(.heartRate(140, at: start.addingTimeInterval(s))) }
        w.close()  // the app died here: no .end event

        m.reloadRuns()
        XCTAssertNil(m.runs.first?.end)
        m.unfinished = m.runs.first
        m.saveUnfinished()
        let saved = try XCTUnwrap(m.runs.first)
        XCTAssertEqual(saved.end?.timeIntervalSince(start) ?? 0, 600, accuracy: 1)
        XCTAssertEqual(saved.summary?.activeTime ?? 0, 600, accuracy: 2)
        XCTAssertEqual(m.store.events(meta.id).last?.k, .end)
    }
}
