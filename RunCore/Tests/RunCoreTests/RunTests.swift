import XCTest
@testable import RunCore
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Plays events through the processor the way the app does, including the step markers the app logs.
func playSession(_ events: [LogEvent], steps: [Step], mode: RunMode, profile: Profile = Profile(),
                 config: AlertConfig = AlertConfig(), liveTimed: Bool = false)
    -> (processor: RunProcessor, outputs: [RunOutput], logged: [LogEvent]) {
    var p = RunProcessor(steps: steps, mode: mode, profile: profile, config: config, liveTimed: liveTimed)
    var outputs: [RunOutput] = []
    var logged: [LogEvent] = []
    for e in events {
        logged.append(e)
        let o = p.handle(e)
        for x in o {
            switch x {
            case .stepStarted(let i, _): logged.append(.marker(.step, index: i, text: p.engine.steps[i].title, at: e.t))
            case .finished: logged.append(.marker(.step, index: p.engine.steps.count, text: "After workout", at: e.t))
            default: break
            }
        }
        outputs += o
    }
    return (p, outputs, logged)
}

func sentAlerts(_ outputs: [RunOutput]) -> [Alert] {
    outputs.compactMap { if case .decision(let d) = $0, d.sent { return d.alert } else { return nil } }
}

final class ProcessorTests: XCTestCase {
    let profile = Profile()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testTreadmillIntervalsArePreScheduledNotSentTwice() throws {
        let steps = try WorkoutParser.parse("5min wu E, 4x(1min I / 1min jog), 5min cd E", profile: profile)
        let events = RunSimulator.events(steps: steps, mode: .treadmill, profile: profile, start: start)

        var p = RunProcessor(steps: steps, mode: .treadmill, profile: profile, config: AlertConfig(), liveTimed: false)
        _ = p.handle(events[0])
        let schedule = p.schedule(now: start, formatter: MessageFormatter(symbols: false))
        XCTAssertEqual(schedule.count, 10)  // 9 step changes + done
        XCTAssertEqual(schedule[0].date, start.addingTimeInterval(300))
        XCTAssertEqual(schedule[0].message.title, "> I 1/4 1min")
        XCTAssertEqual(schedule[9].message.title, "DONE")

        let run = playSession(events, steps: steps, mode: .treadmill)
        let starts = run.outputs.compactMap { o -> (Int, Bool)? in
            if case .stepStarted(let i, let s) = o { return (i, s) } else { return nil }
        }
        XCTAssertEqual(starts.map { $0.0 }, Array(0..<10))
        XCTAssertEqual(starts[0].1, false, "the start buzz is sent live")
        XCTAssertTrue(starts.dropFirst().allSatisfy { $0.1 }, "the rest were pre-scheduled with iOS")
        XCTAssertTrue(run.outputs.contains(.finished(scheduled: true)))
    }

    func testSteadyEasyRunDoesNotBuzz() throws {
        let steps = try WorkoutParser.parse("40min E", profile: profile)
        let events = RunSimulator.events(steps: steps, mode: .outdoor, profile: profile, start: start)
        let run = playSession(events, steps: steps, mode: .outdoor)
        XCTAssertEqual(sentAlerts(run.outputs), [])
    }

    func testTwoMinuteDriftOverZone2GivesExactlyOneAlert() throws {
        let steps = try WorkoutParser.parse("40min E", profile: profile)
        var o = RunSimulator.Options()
        o.hrSpikeAt = 600
        let events = RunSimulator.events(steps: steps, mode: .outdoor, profile: profile, start: start, options: o)
        let alerts = sentAlerts(playSession(events, steps: steps, mode: .outdoor).outputs)
        XCTAssertEqual(alerts.count, 1)
        if case .hrHigh(_, let ceiling)? = alerts.first { XCTAssertEqual(ceiling, 152) } else { XCTFail("expected HR alert") }
    }

    func testPausedTimeIsNotRunningTime() throws {
        let steps = try WorkoutParser.parse("10min E", profile: profile)
        var o = RunSimulator.Options()
        o.pauseAt = 120
        let events = RunSimulator.events(steps: steps, mode: .outdoor, profile: profile, start: start, options: o)
        let run = playSession(events, steps: steps, mode: .outdoor)
        let end = events.last!.t
        XCTAssertGreaterThan(end.timeIntervalSince(start), 660)
        // 600 s workout + 5 s jog-out + 1 s to the end event; the 60 s pause doesn't count.
        XCTAssertEqual(run.processor.metrics.active(at: end), 606, accuracy: 2)
        XCTAssertEqual(run.processor.metrics.distance, 600 / ((profile.paceRange(.E).lowerBound + profile.paceRange(.E).upperBound) / 2) * 1000, accuracy: 25)
    }

    func testOutdoorDistanceStepsAreSentLiveAndReschedule() throws {
        let steps = try WorkoutParser.parse("4x(400m R / 200m jog)", profile: profile)
        let events = RunSimulator.events(steps: steps, mode: .outdoor, profile: profile, start: start)
        let run = playSession(events, steps: steps, mode: .outdoor)
        let starts = run.outputs.compactMap { o -> Bool? in if case .stepStarted(_, let s) = o { return s } else { return nil } }
        XCTAssertEqual(starts.count, 8)
        XCTAssertTrue(starts.allSatisfy { !$0 })
        XCTAssertTrue(run.outputs.contains(.finished(scheduled: false)))
        XCTAssertGreaterThan(run.outputs.filter { $0 == .reschedule }.count, 8)
    }

    func testFuelRemindersMergeAndAreScheduled() throws {
        let steps = try WorkoutParser.parse("70min E", profile: profile)
        let events = RunSimulator.events(steps: steps, mode: .treadmill, profile: profile, start: start)
        let run = playSession(events, steps: steps, mode: .treadmill)
        let fuel = run.outputs.compactMap { o -> [Fuel]? in if case .fuel(let f, let s) = o, s { return f } else { return nil } }
        XCTAssertEqual(fuel, [[.drink], [.gel, .drink], [.drink]])

        var p = RunProcessor(steps: steps, mode: .treadmill, profile: profile, config: AlertConfig(), liveTimed: false)
        _ = p.handle(events[0])
        let titles = p.schedule(now: start, formatter: MessageFormatter(symbols: false)).prefix(4).map { $0.message.title }
        XCTAssertEqual(titles, ["DRINK", "GEL + DRINK", "DRINK", "DONE"])
    }

    func testShortRunsGetNoFuelReminders() throws {
        let steps = try WorkoutParser.parse("45min E", profile: profile)
        let p = RunProcessor(steps: steps, mode: .outdoor, profile: profile, config: AlertConfig(), liveTimed: false)
        XCTAssertFalse(p.fuelOn)
    }

    func testReplayModeSendsEverythingLive() throws {
        let steps = try WorkoutParser.parse("2min E, 1min jog", profile: profile)
        let events = RunSimulator.events(steps: steps, mode: .treadmill, profile: profile, start: start)
        let run = playSession(events, steps: steps, mode: .treadmill, liveTimed: true)
        XCTAssertTrue(run.outputs.contains(.stepStarted(index: 1, scheduled: false)))
        XCTAssertTrue(run.outputs.contains(.finished(scheduled: false)))
        XCTAssertEqual(run.processor.schedule(now: start, formatter: MessageFormatter(symbols: false)), [])
    }

    func testSnapshot() throws {
        let steps = try WorkoutParser.parse("1k @5:00-5:10, 2min jog", profile: profile)
        var p = RunProcessor(steps: steps, mode: .outdoor, profile: profile, config: AlertConfig(), liveTimed: false)
        _ = p.handle(LogEvent(.start, at: start))
        _ = p.handle(.heartRate(160, at: start.addingTimeInterval(1)))
        let s = p.snapshot(now: start.addingTimeInterval(2))
        XCTAssertEqual(s.stepTitle, "Run")
        XCTAssertEqual(s.stepRemaining, "1.00 km left")
        XCTAssertEqual(s.hr, 160)
        XCTAssertEqual(s.zone, 3)
        XCTAssertEqual(s.nextStep, "Next: Jog 2min")
        XCTAssertEqual(s.stepNumber, 1)
        XCTAssertEqual(s.stepCount, 2)
        XCTAssertFalse(s.paused)
    }

    func testBandMessages() throws {
        let f = MessageFormatter(symbols: false)
        let step = try WorkoutParser.parse("3x(800m I / 400m jog)", profile: profile)[2]
        XCTAssertEqual(f.step(step).title, "> I 2/3 800m")
        XCTAssertEqual(f.alert(.hrHigh(bpm: 158, ceiling: 152)).title, "HR 158 > 152")
        XCTAssertEqual(f.alert(.paceFast(pace: 252, target: 270...280)).title, "FAST 4:12")
        XCTAssertEqual(f.finished(distance: 12430, active: 3733).body, "12.43 km · 1:02:13")
        XCTAssertEqual(MessageFormatter(symbols: true).step(step).title, "▶ I 2/3 800m")
    }
}

final class LogTests: XCTestCase {
    func testRoundTripAndTornLine() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString).ndjson")
        defer { try? FileManager.default.removeItem(at: url) }
        let t = Date(timeIntervalSince1970: 1_800_000_000.25)
        let events: [LogEvent] = [
            LogEvent(.start, at: t),
            .heartRate(150, rr: [0.4], at: t.addingTimeInterval(1)),
            .fix(lat: 41.1, lon: 29.2, accuracy: 4, speed: 3.1, elevation: nil, at: t.addingTimeInterval(1)),
            .marker(.step, index: 2, text: "Interval 1/6", at: t.addingTimeInterval(2)),
        ]
        let w = try RunLogWriter(url: url)
        for e in events { try w.append(e) }
        w.close()
        XCTAssertEqual(try RunLogReader.read(url), events)

        // Simulate a crash mid-write, then keep appending after relaunch.
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd()
        try h.write(contentsOf: Data(#"{"t":1800000003,"k":"h"#.utf8))
        try h.close()
        let w2 = try RunLogWriter(url: url)
        try w2.append(LogEvent(.end, at: t.addingTimeInterval(5)))
        w2.close()
        let back = try RunLogReader.read(url)
        XCTAssertEqual(back.map { $0.k }, [.start, .hr, .gps, .step, .end], "only the torn line is lost")
    }

    func testMetaIDAndJSON() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let d = Date(timeIntervalSince1970: 1_796_000_000)  // 2026-11-30 00:53:20 UTC
        XCTAssertEqual(RunMeta.makeID(d, calendar: cal), "20261130-005320")
        var m = RunMeta(id: "x", start: d, mode: .treadmill, workoutName: "Easy", workoutText: "40min E", profile: Profile())
        m.treadmill = TreadmillEntry(speedKmh: 10, inclinePercent: 1, distanceKm: 6.5)
        let back = try RunMeta.decoder.decode(RunMeta.self, from: RunMeta.encoder.encode(m))
        XCTAssertEqual(back, m)
    }
}

final class AnalysisTests: XCTestCase {
    let profile = Profile()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testOutdoorIntervalsLapsZonesAndTCX() throws {
        let steps = try WorkoutParser.parse("10min wu E, 4x(400m R / 200m jog), 5min cd E", profile: profile)
        let events = RunSimulator.events(steps: steps, mode: .outdoor, profile: profile, start: start)
        let logged = playSession(events, steps: steps, mode: .outdoor).logged
        let (s, points) = RunAnalysis.analyze(events: logged, steps: steps, mode: .outdoor, profile: profile)

        XCTAssertEqual(Array(s.laps.prefix(steps.count).map { $0.name }), steps.map { $0.title })
        XCTAssertEqual(s.laps[1].distance, 400, accuracy: 15)
        XCTAssertEqual(s.laps[1].kind, .work)
        XCTAssertEqual(s.laps[2].kind, .recovery)
        XCTAssertNotNil(s.laps[1].avgPace)
        XCTAssertNotNil(s.avgHR)
        XCTAssertEqual(s.zoneSeconds.reduce(0, +), s.activeTime, accuracy: 5)
        XCTAssertTrue(s.hasGPS)
        XCTAssertGreaterThan(s.elevationGain, 5)
        XCTAssertEqual(Double(s.avgCadence ?? 0), 168, accuracy: 6)
        XCTAssertNotNil(s.laps[0].compliance)

        let xml = TCXWriter.make(start: start, summary: s, points: points, notes: "Test <notes> & more")
        XCTAssertTrue(xml.contains("<Position>"))
        XCTAssertTrue(xml.contains("<ns3:RunCadence>86</ns3:RunCadence>"))
        XCTAssertTrue(xml.contains("&lt;notes&gt; &amp;"))
        XCTAssertTrue(XMLParser(data: Data(xml.utf8)).parse(), "TCX must be well-formed XML")
    }

    func testTreadmillRunHasNoPositionsAndRescales() throws {
        let steps = try WorkoutParser.parse("20min E", profile: profile)
        let events = RunSimulator.events(steps: steps, mode: .treadmill, profile: profile, start: start)
        let logged = playSession(events, steps: steps, mode: .treadmill).logged
        let plain = RunAnalysis.analyze(events: logged, steps: steps, mode: .treadmill, profile: profile).summary
        let scaled = RunAnalysis.analyze(events: logged, steps: steps, mode: .treadmill, profile: profile, distanceScale: 1.1)
        XCTAssertFalse(scaled.summary.hasGPS)
        XCTAssertEqual(scaled.summary.distance, plain.distance * 1.1, accuracy: 0.01)
        XCTAssertGreaterThan(plain.rawPedometerDistance, 2500)
        let xml = TCXWriter.make(start: start, summary: scaled.summary, points: scaled.points, notes: nil)
        XCTAssertFalse(xml.contains("<Position>"))
        XCTAssertTrue(XMLParser(data: Data(xml.utf8)).parse())
    }

    func testFitnessTestsFromRuns() throws {
        let tt = try WorkoutParser.parse("15min wu E, 5k, 10min cd E", profile: profile)
        let ttLog = playSession(RunSimulator.events(steps: tt, mode: .outdoor, profile: profile, start: start),
                                steps: tt, mode: .outdoor).logged
        let ttSummary = RunAnalysis.analyze(events: ttLog, steps: tt, mode: .outdoor, profile: profile).summary
        let lap = ttSummary.laps[1]
        XCTAssertEqual(lap.distance, 5000, accuracy: 20)
        XCTAssertEqual(FitnessTests.vdot(from: ttSummary) ?? 0, VDOT.from(distance: lap.distance, time: lap.duration), accuracy: 0.01)

        let lt = try WorkoutParser.parse("15min wu E, 30min, 10min cd E", profile: profile)
        let ltRun = RunAnalysis.analyze(
            events: playSession(RunSimulator.events(steps: lt, mode: .outdoor, profile: profile, start: start),
                                steps: lt, mode: .outdoor).logged,
            steps: lt, mode: .outdoor, profile: profile)
        // The simulator holds an untargeted run at Zone 2 ceiling - 4 = 148 bpm.
        XCTAssertEqual(Double(FitnessTests.lthr(summary: ltRun.summary, points: ltRun.points) ?? 0), 148, accuracy: 3)
    }

    func testEfficiencyAndDecouplingOnLongEasyRun() throws {
        let steps = try WorkoutParser.parse("50min E", profile: profile)
        let logged = playSession(RunSimulator.events(steps: steps, mode: .outdoor, profile: profile, start: start),
                                 steps: steps, mode: .outdoor).logged
        let s = RunAnalysis.analyze(events: logged, steps: steps, mode: .outdoor, profile: profile).summary
        XCTAssertNotNil(s.z2MetersPerBeat)
        XCTAssertEqual(s.decoupling ?? 99, 0, accuracy: 5)
    }
}

final class PlanTests: XCTestCase {
    func testDefaultPlanIsValid() {
        let plan = DefaultPlan.halfMarathon
        XCTAssertEqual(plan.weeks.count, 18)
        XCTAssertEqual(plan.problems(), [])
        XCTAssertEqual(plan.problems(profile: Profile(vdot: 55, lthr: 185)), [])
        for w in plan.weeks { XCTAssertTrue((3...4).contains(w.days.count), w.focus) }
        XCTAssertEqual(plan.weeks.last?.days.last?.workout, "21.1k H")
    }

    func testSessionsLandOnTheRightDates() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let wednesday = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15))!
        let sessions = DefaultPlan.halfMarathon.sessions(startingWeekOf: wednesday, calendar: cal)
        let first = cal.dateComponents([.year, .month, .day], from: sessions[0].date)
        XCTAssertEqual([first.year, first.month, first.day], [2026, 12, 8])  // Tuesday of that week
        XCTAssertEqual(sessions[0].id, "w1d2")
        let race = cal.dateComponents([.year, .month, .day], from: sessions.last!.date)
        XCTAssertEqual([race.year, race.month, race.day], [2027, 4, 11])  // Sunday of week 18
    }

    func testCoachRules() {
        XCTAssertTrue(Coach.isQuality("15min wu E, 20min T, 10min cd E"))
        XCTAssertTrue(Coach.isQuality("13k E, 4k H"))
        XCTAssertFalse(Coach.isQuality("40min E, 800m E"))

        let d0 = Date(timeIntervalSince1970: 1_800_000_000)
        func runs(_ values: [Double]) -> [(date: Date, metersPerBeat: Double)] {
            values.enumerated().map { (date: d0.addingTimeInterval(Double($0.offset) * 2 * 86400), metersPerBeat: $0.element) }
        }
        let tired = runs([1.30, 1.31, 1.29, 1.30, 1.22, 1.21])
        XCTAssertNotNil(Coach.fatigueAdvice(easyRuns: tired, todayWorkout: "15min wu E, 20min T, 10min cd E"))
        XCTAssertNil(Coach.fatigueAdvice(easyRuns: tired, todayWorkout: "40min E"), "easy days stay as planned")
        XCTAssertNil(Coach.fatigueAdvice(easyRuns: runs([1.30, 1.31, 1.29, 1.30, 1.22, 1.30]), todayWorkout: "20min T"))

        XCTAssertEqual(Coach.treadmillFactor(old: 1.0, enteredKm: 6.6, pedometerMetres: 6000), 1.05, accuracy: 0.0001)
        XCTAssertEqual(Coach.treadmillFactor(old: 1.0, enteredKm: 30, pedometerMetres: 6000), 1.0, "nonsense ignored")
    }
}
