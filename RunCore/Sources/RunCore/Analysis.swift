import Foundation

public struct LapSummary: Codable, Equatable {
    public var index: Int
    public var name: String
    public var kind: StepKind
    public var startTime: Date
    public var duration: Double
    public var distance: Double
    public var avgHR: Int?
    public var maxHR: Int?
    /// Seconds per km.
    public var avgPace: Double?
    /// Share of the lap (0...1) spent inside its HR/pace targets; nil when it had none.
    public var compliance: Double?
}

public struct RunSummary: Codable, Equatable {
    public var activeTime: Double
    public var distance: Double
    public var avgHR: Int?
    public var maxHR: Int?
    public var avgCadence: Int?
    public var elevationGain: Double
    /// Seconds in zones 1...5.
    public var zoneSeconds: [Double]
    public var laps: [LapSummary]
    /// Pace:HR decoupling between first and second half, % (runs ≥ 40 min).
    public var decoupling: Double?
    /// Metres per heartbeat while in zones 1–2: rises as aerobic fitness builds.
    public var z2MetersPerBeat: Double?
    public var rawPedometerDistance: Double
    public var hasGPS: Bool
}

public struct TrackPoint: Equatable {
    public var t: Date
    public var lat: Double?
    public var lon: Double?
    public var altitude: Double?
    public var distance: Double
    public var hr: Int?
    public var cadence: Int?
    public var lap: Int
}

public enum RunAnalysis {
    private struct LapAcc {
        var index: Int
        var name: String
        var kind: StepKind
        var step: Step?
        var startTime: Date
        var startActive: Double
        var startDistance: Double
        var endActive = 0.0
        var endDistance = 0.0
        var hrWeighted = 0.0
        var hrSeconds = 0.0
        var maxHR = 0
        var inTarget = 0.0
        var judged = 0.0
    }

    /// Rebuilds a run from its log. `steps` are the parsed workout steps (for lap targets), `distanceScale`
    /// rescales distance when you typed the real treadmill distance afterwards.
    public static func analyze(events: [LogEvent], steps: [Step], mode: RunMode, profile: Profile,
                               distanceScale: Double = 1) -> (summary: RunSummary, points: [TrackPoint]) {
        let flatSteps = mode == .treadmill ? Workout.forTreadmill(steps, profile: profile) : steps
        var m = LiveMetrics(mode: mode, treadmillFactor: profile.treadmillFactor)
        var points: [TrackPoint] = []
        var laps: [LapAcc] = []
        var zoneSeconds = [Double](repeating: 0, count: 5)
        var hrWeighted = 0.0, hrSeconds = 0.0, maxHR = 0
        var cadenceSum = 0.0, cadenceCount = 0.0
        var halfSamples: [(active: Double, distance: Double, hr: Int)] = []
        var z2Distance = 0.0, z2Beats = 0.0, z2Seconds = 0.0
        var prev: (t: Date, hr: Int, active: Double, distance: Double)?

        func closeLap(active: Double, distance: Double) {
            guard !laps.isEmpty else { return }
            laps[laps.count - 1].endActive = active
            laps[laps.count - 1].endDistance = distance
        }

        for e in events {
            let accepted = m.apply(e)
            let active = m.active(at: e.t)

            if e.k == .step, let i = e.i {
                if let last = laps.last, last.index == i, active - last.startActive < 1 { laps.removeLast() }
                closeLap(active: active, distance: m.distance)
                let step = i < flatSteps.count ? flatSteps[i] : nil
                laps.append(LapAcc(index: i, name: e.text ?? step?.title ?? "Step \(i + 1)", kind: step?.kind ?? .work,
                                   step: step, startTime: e.t, startActive: active, startDistance: m.distance))
            } else if (e.k == .start) && laps.isEmpty {
                laps.append(LapAcc(index: 0, name: flatSteps.first?.title ?? "Run", kind: flatSteps.first?.kind ?? .work,
                                   step: flatSteps.first, startTime: e.t, startActive: 0, startDistance: 0))
            }

            // Integrate heart rate between samples (capped at 5 s so gaps don't count).
            if e.k == .hr, let bpm = e.hr, bpm > 0 {
                if let p = prev, m.running {
                    let dt = min(5, e.t.timeIntervalSince(p.t))
                    if dt > 0 {
                        zoneSeconds[profile.zone(of: p.hr) - 1] += dt
                        hrWeighted += Double(p.hr) * dt
                        hrSeconds += dt
                        if !laps.isEmpty {
                            laps[laps.count - 1].hrWeighted += Double(p.hr) * dt
                            laps[laps.count - 1].hrSeconds += dt
                            if let step = laps[laps.count - 1].step, step.hr != nil || step.pace != nil {
                                var ok = true
                                if let r = step.hr, !r.contains(p.hr) { ok = false }
                                if let r = step.pace, mode == .outdoor {
                                    if let pace = m.currentPace { if pace < r.lowerBound * 0.97 || pace > r.upperBound * 1.03 { ok = false } }
                                }
                                laps[laps.count - 1].judged += dt
                                if ok { laps[laps.count - 1].inTarget += dt }
                            }
                        }
                        let dd = m.distance - p.distance
                        if profile.zone(of: p.hr) <= 2, dd / dt > 1.5 {
                            z2Distance += dd
                            z2Beats += Double(p.hr) * dt / 60
                            z2Seconds += dt
                        }
                    }
                }
                if m.running {
                    maxHR = max(maxHR, bpm)
                    if !laps.isEmpty { laps[laps.count - 1].maxHR = max(laps[laps.count - 1].maxHR, bpm) }
                    halfSamples.append((active, m.distance, bpm))
                }
                prev = (e.t, bpm, active, m.distance)
            }

            if e.k == .steps, m.running, let c = e.cad, c > 0 {
                cadenceSum += c
                cadenceCount += 1
            }

            // Track points for export: one per second at most.
            if m.running && (e.k == .hr || accepted || e.k == .steps) {
                var tp = TrackPoint(t: e.t, lat: nil, lon: nil, altitude: nil, distance: m.distance * distanceScale,
                                    hr: m.freshHR(at: e.t), cadence: m.cadence.map { Int($0.rounded()) },
                                    lap: max(0, laps.count - 1))
                if accepted, let f = m.lastFix {
                    tp.lat = f.lat
                    tp.lon = f.lon
                    tp.altitude = f.ele
                }
                if let last = points.last, Int(last.t.timeIntervalSince1970) == Int(e.t.timeIntervalSince1970) {
                    if tp.lat == nil { tp.lat = last.lat; tp.lon = last.lon; tp.altitude = last.altitude }
                    points[points.count - 1] = tp
                } else {
                    points.append(tp)
                }
            }
        }

        let endTime = events.last?.t ?? Date()
        let totalActive = m.active(at: endTime)
        closeLap(active: totalActive, distance: m.distance)

        // Kept 1:1 with `laps` so TrackPoint.lap indexes stay valid.
        let lapSummaries: [LapSummary] = laps.map { l in
            let duration = l.endActive - l.startActive
            let dist = (l.endDistance - l.startDistance) * distanceScale
            return LapSummary(index: l.index, name: l.name, kind: l.kind, startTime: l.startTime, duration: duration,
                              distance: dist,
                              avgHR: l.hrSeconds > 0 ? Int((l.hrWeighted / l.hrSeconds).rounded()) : nil,
                              maxHR: l.maxHR > 0 ? l.maxHR : nil,
                              avgPace: dist > 20 ? duration / dist * 1000 : nil,
                              compliance: l.judged >= 10 ? l.inTarget / l.judged : nil)
        }

        var decoupling: Double?
        if totalActive >= 40 * 60, halfSamples.count > 20 {
            let half = totalActive / 2
            let first = halfSamples.filter { $0.active <= half }, second = halfSamples.filter { $0.active > half }
            func ef(_ s: [(active: Double, distance: Double, hr: Int)]) -> Double? {
                guard let a = s.first, let b = s.last, b.active > a.active else { return nil }
                let avgHR = Double(s.map { $0.hr }.reduce(0, +)) / Double(s.count)
                return (b.distance - a.distance) / (b.active - a.active) / avgHR
            }
            if let e1 = ef(first), let e2 = ef(second), e1 > 0 { decoupling = (e1 - e2) / e1 * 100 }
        }

        let summary = RunSummary(
            activeTime: totalActive,
            distance: m.distance * distanceScale,
            avgHR: hrSeconds > 0 ? Int((hrWeighted / hrSeconds).rounded()) : nil,
            maxHR: maxHR > 0 ? maxHR : nil,
            avgCadence: cadenceCount > 0 ? Int((cadenceSum / cadenceCount).rounded()) : nil,
            elevationGain: m.elevation.gain,
            zoneSeconds: zoneSeconds,
            laps: lapSummaries,
            decoupling: decoupling,
            z2MetersPerBeat: z2Seconds >= 600 && z2Beats > 0 ? z2Distance * distanceScale / z2Beats : nil,
            rawPedometerDistance: m.rawPedometerDistance,
            hasGPS: points.contains { $0.lat != nil })
        return (summary, points)
    }
}

/// Field tests: turn a finished run into new fitness numbers.
public enum FitnessTests {
    /// VDOT from the longest work lap of at least 1.5 km (or the whole run).
    public static func vdot(from s: RunSummary) -> Double? {
        let work = s.laps.filter { $0.kind == .work && $0.distance >= 1500 }
        if let best = work.max(by: { $0.distance < $1.distance }) {
            return VDOT.from(distance: best.distance, time: best.duration)
        }
        return s.distance >= 1500 ? VDOT.from(distance: s.distance, time: s.activeTime) : nil
    }

    /// LTHR = average HR over the last 20 minutes of a work lap lasting at least 20 minutes (Friel's 30-min test).
    public static func lthr(summary s: RunSummary, points: [TrackPoint]) -> Int? {
        guard let lap = s.laps.filter({ $0.kind == .work && $0.duration >= 20 * 60 }).max(by: { $0.duration < $1.duration }),
              let lapPos = s.laps.firstIndex(of: lap) else { return nil }
        let lapPoints = points.filter { $0.lap == lapPos }
        guard let end = lapPoints.last?.t else { return nil }
        let hrs = lapPoints.filter { end.timeIntervalSince($0.t) <= 20 * 60 }.compactMap { $0.hr }
        guard hrs.count >= 60 else { return nil }
        return Int((Double(hrs.reduce(0, +)) / Double(hrs.count)).rounded())
    }
}
