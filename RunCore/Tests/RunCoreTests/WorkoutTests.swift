import XCTest
@testable import RunCore

final class WorkoutParserTests: XCTestCase {
    let profile = Profile()

    func testIntervalWorkoutFlattensWithReps() throws {
        let steps = try WorkoutParser.parse("15min wu E, 6x(800m I / 400m jog), 10min cd E", profile: profile)
        XCTAssertEqual(steps.count, 1 + 12 + 1)
        XCTAssertEqual(steps[0].kind, .warmup)
        XCTAssertEqual(steps[0].goal, .time(900))
        XCTAssertEqual(steps[1].goal, .distance(800))
        XCTAssertEqual(steps[1].paceRef, .I)
        XCTAssertEqual(steps[1].rep, "1/6")
        XCTAssertEqual(steps[2].kind, .recovery)
        XCTAssertEqual(steps[2].label, "JOG")
        XCTAssertEqual(steps[12].rep, "6/6")
        XCTAssertEqual(steps[13].kind, .cooldown)
        XCTAssertEqual(steps[1].title, "Interval 1/6")
    }

    func testEasyImpliesZone2Ceiling() throws {
        let s = try WorkoutParser.parse("40min E", profile: profile)[0]
        XCTAssertEqual(s.hrCeiling, 152)
        XCTAssertFalse(s.paceAlerts, "easy runs get HR alerts, not pace nudges")
        let t = try WorkoutParser.parse("20min T", profile: profile)[0]
        XCTAssertNil(t.hr)
        XCTAssertTrue(t.paceAlerts)
    }

    func testExplicitTargetsAndUnits() throws {
        let steps = try WorkoutParser.parse("1.5km @4:30-4:40 <165, 90s rest, 10 min Z2, 1h hr140-150, 2mi", profile: profile)
        XCTAssertEqual(steps[4].goal, .distance(2 * 1609.344))
        XCTAssertEqual(steps[0].goal, .distance(1500))
        XCTAssertEqual(steps[0].pace, 270...280)
        XCTAssertEqual(steps[0].hr, 0...165)
        XCTAssertEqual(steps[1].goal, .time(90))
        XCTAssertEqual(steps[1].kind, .recovery)
        XCTAssertEqual(steps[2].goal, .time(600))
        XCTAssertEqual(steps[2].hr, profile.range(zone: 2))
        XCTAssertEqual(steps[3].goal, .time(3600))
        XCTAssertEqual(steps[3].hr, 140...150)
    }

    func testOpenStepAndSingleRepeat() throws {
        let steps = try WorkoutParser.parse("open E, 4x200m R", profile: profile)
        XCTAssertEqual(steps[0].goal, .open)
        XCTAssertEqual(steps.count, 5)
        XCTAssertEqual(steps[4].rep, "4/4")
    }

    func testNestedRepeatsAndTrailingComma() throws {
        let steps = try WorkoutParser.parse("2x(3x(200m R / 200m jog) / 3min rest),", profile: profile)
        XCTAssertEqual(steps.count, 2 * (6 + 1))
        XCTAssertEqual(steps[0].rep, "1/2")
    }

    func testSinglePaceGetsPlusMinusFive() throws {
        XCTAssertEqual(try WorkoutParser.parse("1k @4:30/km", profile: profile)[0].pace, 265...275)
    }

    func testErrorsAreReadable() {
        XCTAssertThrowsError(try WorkoutParser.parse("", profile: profile))
        XCTAssertThrowsError(try WorkoutParser.parse("E", profile: profile)) { e in
            XCTAssertTrue("\(e)".contains("needs an amount"))
        }
        XCTAssertThrowsError(try WorkoutParser.parse("10min banana", profile: profile)) { e in
            XCTAssertTrue("\(e)".contains("banana"))
        }
        XCTAssertThrowsError(try WorkoutParser.parse("3x(400m R", profile: profile))
        XCTAssertThrowsError(try WorkoutParser.parse("10furlongs", profile: profile))
        XCTAssertThrowsError(try WorkoutParser.parse("1k @4:75", profile: profile))
        XCTAssertThrowsError(try WorkoutParser.parse("1k <300", profile: profile))
        XCTAssertThrowsError(try WorkoutParser.parse("101x200m", profile: profile))
    }

    func testTreadmillConvertsDistanceToTimeAtTargetPace() throws {
        let steps = try WorkoutParser.parse("1k @5:00-5:10, 10min E", profile: profile)
        let t = Workout.forTreadmill(steps, profile: profile)
        XCTAssertEqual(t[0].goal, .time(305))
        XCTAssertEqual(t[1].goal, .time(600))
    }

    func testEstimate() throws {
        let steps = try WorkoutParser.parse("10min E, 1k @5:00-5:00, open", profile: profile)
        let e = Workout.estimate(steps, profile: profile)
        XCTAssertEqual(e.seconds, 900, accuracy: 0.001)
        XCTAssertTrue(e.hasOpen)
    }

    func testFormatting() {
        XCTAssertEqual(Fmt.clock(3725), "1:02:05")
        XCTAssertEqual(Fmt.clock(272), "4:32")
        XCTAssertEqual(Fmt.km(12434), "12.43")
        XCTAssertEqual(Fmt.km(5), "0.01")
        XCTAssertEqual(Fmt.distanceShort(800), "800m")
        XCTAssertEqual(Fmt.distanceShort(1500), "1.5k")
        XCTAssertEqual(Fmt.distanceShort(16000), "16k")
        XCTAssertEqual(Fmt.distanceShort(21100), "21.1k")
        XCTAssertEqual(Fmt.durationShort(90), "90s")
        XCTAssertEqual(Fmt.durationShort(600), "10min")
        XCTAssertEqual(Fmt.durationShort(3900), "1h05")
        XCTAssertEqual(Fmt.pace(nil), "--:--")
        XCTAssertEqual(Fmt.decimal(-1.5, places: 1), "-1.5")
    }
}

final class ProfileTests: XCTestCase {
    func testZonesFromLTHR() {
        let p = Profile()
        XCTAssertEqual(p.zoneTops, [143, 152, 160, 169])
        XCTAssertEqual(p.zone(of: 120), 1)
        XCTAssertEqual(p.zone(of: 152), 2)
        XCTAssertEqual(p.zone(of: 153), 3)
        XCTAssertEqual(p.zone(of: 190), 5)
        XCTAssertEqual(p.range(zone: 2), 144...152)
        XCTAssertEqual(p.range(zone: 5), 170...250)
    }

    func testVDOTMatchesDanielsTable() {
        // Daniels: a 25:00 5K is VDOT ~38.3.
        XCTAssertEqual(VDOT.from(distance: 5000, time: 1500), 38.3, accuracy: 0.1)
        let v = VDOT.from(distance: 5000, time: 1500)
        XCTAssertEqual(VDOT.raceTime(vdot: v, distance: 5000), 1500, accuracy: 1)
    }

    func testPacesAreOrderedAndPlausible() {
        let p = Profile(vdot: 40)
        let e = p.paceRange(.E), m = p.paceRange(.M), h = p.paceRange(.H), t = p.paceRange(.T)
        let i = p.paceRange(.I), r = p.paceRange(.R)
        XCTAssertTrue(e.lowerBound > m.upperBound)
        XCTAssertTrue(m.lowerBound > h.upperBound)
        XCTAssertTrue(h.lowerBound > t.upperBound - 10)
        XCTAssertTrue(t.lowerBound > i.upperBound)
        XCTAssertTrue(i.lowerBound > r.upperBound)
        // VDOT 40 threshold pace is about 5:06/km in Daniels' tables.
        XCTAssertEqual((t.lowerBound + t.upperBound) / 2, 306, accuracy: 10)
        // VDOT 40 half marathon is about 1:51 in Daniels' tables.
        XCTAssertEqual(VDOT.raceTime(vdot: 40, distance: 21097.5), 6720, accuracy: 120)
    }

    func testProfileDecodesOldDataWithMissingKeys() throws {
        let p = try JSONDecoder().decode(Profile.self, from: Data(#"{"vdot": 45}"#.utf8))
        XCTAssertEqual(p.vdot, 45)
        XCTAssertEqual(p.lthr, 171)
        let bad = try JSONDecoder().decode(Profile.self, from: Data(#"{"lthr": 180, "zoneTops": [5, 4, 3, 2]}"#.utf8))
        XCTAssertEqual(bad.zoneTops, Profile.zoneTops(lthr: 180))
    }
}
