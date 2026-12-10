import XCTest
@testable import RunCore

final class SensorTests: XCTestCase {
    func testHeartRate8Bit() {
        XCTAssertEqual(HeartRateParser.parse([0x00, 72])?.bpm, 72)
        XCTAssertNil(HeartRateParser.parse([0x00]))
    }

    func testHeartRate16BitWithContactEnergyAndRR() {
        // flags: 16-bit (0x01) | contact detected (0x02) | contact supported (0x04) | energy (0x08) | RR (0x10)
        let m = HeartRateParser.parse([0x1F, 0x2C, 0x01, 0x10, 0x00, 0x00, 0x04, 0x00, 0x02])
        XCTAssertEqual(m?.bpm, 300)
        XCTAssertEqual(m?.contact, true)
        XCTAssertEqual(m?.rr, [1.0, 0.5])
        XCTAssertNil(HeartRateParser.parse([0x01, 0x2C]))
    }

    func testGPSFilterRejectsBadFixesAndJumps() {
        var f = GPSFilter()
        let t0 = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(f.add(lat: 41, lon: 29, accuracy: 5, speed: 3, at: t0), 0)
        XCTAssertNil(f.add(lat: 41.0001, lon: 29, accuracy: 50, speed: 3, at: t0.addingTimeInterval(1)), "inaccurate")
        let d = f.add(lat: 41.00003, lon: 29, accuracy: 5, speed: 3, at: t0.addingTimeInterval(1))
        XCTAssertEqual(d ?? 0, 3.34, accuracy: 0.05)
        XCTAssertNil(f.add(lat: 41.01, lon: 29, accuracy: 5, speed: 3, at: t0.addingTimeInterval(2)), "1 km in 1 s")
        XCTAssertEqual(f.add(lat: 41.000031, lon: 29, accuracy: 5, speed: 0.1, at: t0.addingTimeInterval(3)), 0, "standing still")
    }

    func testGPSFilterReanchorsAfterRepeatedJumps() {
        var f = GPSFilter()
        let t0 = Date(timeIntervalSince1970: 0)
        _ = f.add(lat: 0, lon: 0, accuracy: 5, speed: nil, at: t0)  // bad anchor
        XCTAssertNil(f.add(lat: 1, lon: 0, accuracy: 5, speed: nil, at: t0.addingTimeInterval(1)))
        XCTAssertNil(f.add(lat: 1, lon: 0, accuracy: 5, speed: nil, at: t0.addingTimeInterval(2)))
        XCTAssertEqual(f.add(lat: 1, lon: 0, accuracy: 5, speed: nil, at: t0.addingTimeInterval(3)), 0)
        XCTAssertNotNil(f.add(lat: 1.00003, lon: 0, accuracy: 5, speed: 3, at: t0.addingTimeInterval(4)))
    }

    func testPaceWindowAndElevation() {
        var w = PaceWindow()
        let t0 = Date(timeIntervalSince1970: 0)
        for s in 0...30 { w.add(at: t0.addingTimeInterval(Double(s)), distance: Double(s) * 4) }  // 4 m/s = 4:10/km
        XCTAssertEqual(w.pace ?? 0, 250, accuracy: 0.5)
        var g = ElevationGain()
        for a in [0.0, 1, 0.5, 3, 2.5, 6, 1, 4] { g.add(a) }
        XCTAssertEqual(g.gain, 9, accuracy: 0.001)
    }
}

final class EngineTests: XCTestCase {
    let profile = Profile()

    func testTimeStepsCarryExactBoundaries() throws {
        var e = WorkoutEngine(steps: try WorkoutParser.parse("60s E, 30s jog, 60s E", profile: profile))
        XCTAssertEqual(e.update(active: 59, distance: 0), [])
        // App was asleep and wakes at 95 s: both boundaries fire, and step 3 started at exactly 90 s.
        XCTAssertEqual(e.update(active: 95, distance: 0), [.stepStarted(1), .stepStarted(2)])
        XCTAssertEqual(e.stepStartActive, 90)
        XCTAssertEqual(e.remainingSeconds(active: 95), 55)
        XCTAssertEqual(e.update(active: 150, distance: 0), [.finished])
        XCTAssertTrue(e.isFinished)
    }

    func testDistanceStepsAndSkip() throws {
        var e = WorkoutEngine(steps: try WorkoutParser.parse("400m R, open jog, 1k E", profile: profile))
        XCTAssertEqual(e.update(active: 80, distance: 390), [])
        XCTAssertEqual(e.remainingMetres(distance: 390), 10)
        XCTAssertEqual(e.update(active: 82, distance: 405), [.stepStarted(1)])
        XCTAssertEqual(e.stepStartDistance, 400)
        XCTAssertEqual(e.update(active: 500, distance: 2000), [], "open step waits for skip")
        XCTAssertEqual(e.skip(active: 500, distance: 2000), [.stepStarted(2)])
        XCTAssertEqual(e.progress(active: 600, distance: 2500) ?? 0, 0.5, accuracy: 0.001)
    }

    func testTimedBoundariesStopAtFirstNonTimeStep() throws {
        let e = WorkoutEngine(steps: try WorkoutParser.parse("60s E, 30s jog, 1k E, 60s E", profile: profile))
        let now = Date(timeIntervalSince1970: 1000)
        let b = e.timedBoundaries(active: 10, now: now)
        XCTAssertEqual(b.map { $0.index }, [1, 2])
        XCTAssertEqual(b[0].date, now.addingTimeInterval(50))
        XCTAssertEqual(b[1].date, now.addingTimeInterval(80))
    }
}

final class AlertPolicyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 10_000)
    var easy: Step!

    override func setUpWithError() throws {
        easy = try WorkoutParser.parse("60min E", profile: Profile())[0]
    }

    func input(_ s: Double, hr: Int?, step: Step? = nil, elapsed: Double? = nil) -> AlertPolicy.Input {
        AlertPolicy.Input(now: t0.addingTimeInterval(s), stepIndex: 0, step: step ?? easy,
                          stepElapsed: elapsed ?? (s + 300), stepDistance: 0, stepProgress: 0.5,
                          hr: hr, hrAge: hr == nil ? 60 : 0, outdoor: true, nextBoundary: nil)
    }

    func sent(_ p: inout AlertPolicy, from: Int, to: Int, hr: (Int) -> Int?) -> [Int: Alert] {
        var out: [Int: Alert] = [:]
        for s in from...to {
            for d in p.evaluate(input(Double(s), hr: hr(s))) where d.sent { out[s] = d.alert }
        }
        return out
    }

    func testShortSpikeIsIgnoredAndSustainedBreachAlertsOnce() {
        var p = AlertPolicy(config: AlertConfig())
        // 10 s over the ceiling: ignored.
        XCTAssertTrue(sent(&p, from: 0, to: 30, hr: { $0 < 10 ? 160 : 145 }).isEmpty)
        // Sustained 158 for 100 s: one alert at the 15 s mark, then quiet (repeat gap is 120 s).
        let alerts = sent(&p, from: 100, to: 200, hr: { _ in 158 })
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts[115], .hrHigh(bpm: 158, ceiling: 152))
    }

    func testRepeatsWhileStillOverAfterGap() {
        var p = AlertPolicy(config: AlertConfig())
        let alerts = sent(&p, from: 0, to: 300, hr: { _ in 158 })
        XCTAssertEqual(alerts.keys.sorted(), [15, 135, 255])
    }

    func testHoveringJustUnderCeilingDoesNotRearm() {
        var p = AlertPolicy(config: AlertConfig())
        // Over for 10 s, then 151 (inside the 3 bpm hysteresis band) for 20 s, then over for 5 s:
        // still the same breach, so the dwell is already satisfied.
        let alerts = sent(&p, from: 0, to: 40, hr: { s in s < 10 ? 156 : (s < 30 ? 151 : 156) })
        XCTAssertEqual(alerts.keys.sorted(), [30])
    }

    func testGraceAtStepStart() {
        var p = AlertPolicy(config: AlertConfig())
        var decisions: [AlertDecision] = []
        for s in 0...59 { decisions += p.evaluate(input(Double(s), hr: 170, elapsed: Double(s))) }
        XCTAssertTrue(decisions.allSatisfy { !$0.sent })
        XCTAssertEqual(decisions.first?.reason, "first 60s of a step")
        XCTAssertTrue(p.evaluate(input(60, hr: 170, elapsed: 60)).contains { $0.sent })
    }

    func testGlobalGap() {
        var p = AlertPolicy(config: AlertConfig())
        p.noteSent(at: t0.addingTimeInterval(14))  // a step change buzzed at 14 s
        var firstSent: Int?
        var heldReason: String?
        for s in 0...30 {
            for d in p.evaluate(input(Double(s), hr: 170)) {
                if d.sent && firstSent == nil { firstSent = s }
                if !d.sent { heldReason = d.reason }
            }
        }
        // Dwell is met at 15 s but the band buzzed at 14 s, so the HR alert waits until 22 s.
        XCTAssertEqual(firstSent, 22)
        XCTAssertEqual(heldReason, "less than 8s since last buzz")
    }

    func testSignalLostAndBack() {
        var p = AlertPolicy(config: AlertConfig())
        var alerts = sent(&p, from: 0, to: 5, hr: { _ in 140 })
        XCTAssertTrue(alerts.isEmpty)
        var lostAt: Int?
        for s in 6...60 {
            let x = AlertPolicy.Input(now: t0.addingTimeInterval(Double(s)), stepIndex: 0, step: easy, stepElapsed: 400,
                                      stepDistance: 0, stepProgress: 0.5, hr: nil, hrAge: Double(s - 5),
                                      outdoor: true, nextBoundary: nil)
            for d in p.evaluate(x) where d.sent { lostAt = s; XCTAssertEqual(d.alert, .hrLost) }
        }
        XCTAssertEqual(lostAt, 35)
        alerts = sent(&p, from: 61, to: 62, hr: { _ in 140 })
        XCTAssertEqual(alerts[61], .hrBack)
    }

    func testPaceNudgesUseLapPaceTwicePerRep() throws {
        let rep = try WorkoutParser.parse("1k @4:30-4:40", profile: Profile())[0]
        var p = AlertPolicy(config: AlertConfig())
        func x(_ dist: Double, _ elapsed: Double) -> AlertPolicy.Input {
            AlertPolicy.Input(now: t0.addingTimeInterval(elapsed), stepIndex: 3, step: rep, stepElapsed: elapsed,
                              stepDistance: dist, stepProgress: dist / 1000, hr: nil, hrAge: 99, outdoor: true,
                              nextBoundary: nil)
        }
        XCTAssertTrue(p.evaluate(x(150, 36)).isEmpty)
        // 200 m in 48 s = 4:00/km: way too fast.
        let first = p.evaluate(x(200, 48))
        XCTAssertEqual(first.first?.alert, .paceFast(pace: 240, target: 270...280))
        XCTAssertTrue(p.evaluate(x(300, 75)).isEmpty, "no repeat before halfway")
        // Halfway at 4:35/km: on target, nothing to say.
        XCTAssertTrue(p.evaluate(x(500, 137.5)).isEmpty)
        XCTAssertTrue(p.evaluate(x(900, 250)).isEmpty, "max two checks per rep")
    }
}
