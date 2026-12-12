import XCTest
@testable import RunCore

final class HeartRateImportTests: XCTestCase {
    let profile = Profile()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testDensifyInterpolatesShortGapsAndLeavesLongOnesEmpty() {
        let hr = HeartRateImport.densify([(start, 100), (start.addingTimeInterval(10), 110),
                                          (start.addingTimeInterval(10), 999),  // duplicate time from another source
                                          (start.addingTimeInterval(400), 150)])
        XCTAssertEqual(hr.count, 12, "0…10 s at 1 Hz, then the lone sample after the 390 s gap")
        XCTAssertEqual(hr[5].hr, 105)
        XCTAssertEqual(hr[10].hr, 110)
        XCTAssertEqual(hr.last?.hr, 150)
        XCTAssertTrue(hr.allSatisfy { $0.k == .hr })
    }

    func testMergeKeepsOrderAndOnlyFillsRunsWithoutHeartRate() {
        let run = [LogEvent(.start, at: start), .fix(lat: 0, lon: 0, accuracy: 5, speed: 3, elevation: nil, at: start.addingTimeInterval(5)),
                   LogEvent(.end, at: start.addingTimeInterval(10))]
        let hr = HeartRateImport.densify([(start.addingTimeInterval(-30), 90), (start.addingTimeInterval(20), 140)])
        let merged = HeartRateImport.merge(run, with: hr)
        XCTAssertEqual(merged.first?.k, .start)
        XCTAssertEqual(merged.last?.k, .end, "heart rate after the run's end is dropped")
        XCTAssertEqual(merged.filter { $0.k == .hr }.count, 10, "only the samples inside the run")
        XCTAssertEqual(merged.map { $0.t }, merged.map { $0.t }.sorted())

        let withOwn = run + [.heartRate(120, at: start.addingTimeInterval(9))]
        XCTAssertEqual(HeartRateImport.merge(withOwn, with: hr), withOwn)
    }

    /// The band records a sample every 5 s or so; after import the run should analyse like one with a live strap.
    func testImportedHeartRateGivesZonesAndLapHeartRate() throws {
        let steps = try WorkoutParser.parse("10min wu E, 3x(1k I / 400m jog), 5min cd E", profile: profile)
        let live = playSession(RunSimulator.events(steps: steps, mode: .outdoor, profile: profile, start: start),
                               steps: steps, mode: .outdoor).logged
        let withoutHR = live.filter { $0.k != .hr }
        let sparse = live.filter { $0.k == .hr }.enumerated().filter { $0.offset % 5 == 0 }.map { (t: $0.element.t, bpm: $0.element.hr!) }

        let imported = HeartRateImport.merge(withoutHR, with: HeartRateImport.densify(sparse))
        let a = RunAnalysis.analyze(events: imported, steps: steps, mode: .outdoor, profile: profile).summary
        let b = RunAnalysis.analyze(events: live, steps: steps, mode: .outdoor, profile: profile).summary
        XCTAssertNil(RunAnalysis.analyze(events: withoutHR, steps: steps, mode: .outdoor, profile: profile).summary.avgHR)
        XCTAssertEqual(Double(a.avgHR ?? 0), Double(b.avgHR ?? 0), accuracy: 2)
        XCTAssertEqual(a.zoneSeconds.reduce(0, +), a.activeTime, accuracy: 15)
        XCTAssertEqual(a.laps.count, b.laps.count)
        XCTAssertNotNil(a.laps[1].avgHR)
        XCTAssertEqual(a.distance, b.distance, accuracy: 1)
    }
}
