import Foundation

public enum EngineEvent: Equatable {
    case stepStarted(Int)
    case finished
}

/// Walks a flat list of steps. Time comes in as "active seconds" (pauses already removed), so the engine
/// never needs a timer and gives the same answer whether the app was awake every second or not.
public struct WorkoutEngine {
    public let steps: [Step]
    /// Equals steps.count once the workout is finished (recording may continue).
    public private(set) var index = 0
    public private(set) var stepStartActive = 0.0
    public private(set) var stepStartDistance = 0.0

    public init(steps: [Step]) { self.steps = steps }

    public var isFinished: Bool { index >= steps.count }
    public var current: Step? { isFinished ? nil : steps[index] }
    public var next: Step? { index + 1 < steps.count ? steps[index + 1] : nil }

    public mutating func update(active: Double, distance: Double) -> [EngineEvent] {
        var out: [EngineEvent] = []
        while let s = current {
            switch s.goal {
            case .time(let d):
                guard active - stepStartActive >= d else { return out }
                // Carry the exact boundary so later steps stay aligned with pre-scheduled notifications.
                advance(active: stepStartActive + d, distance: distance)
            case .distance(let m):
                guard distance - stepStartDistance >= m else { return out }
                advance(active: active, distance: stepStartDistance + m)
            case .open:
                return out
            }
            out.append(isFinished ? .finished : .stepStarted(index))
        }
        return out
    }

    public mutating func skip(active: Double, distance: Double) -> [EngineEvent] {
        guard !isFinished else { return [] }
        advance(active: active, distance: distance)
        return [isFinished ? .finished : .stepStarted(index)]
    }

    private mutating func advance(active: Double, distance: Double) {
        index += 1
        stepStartActive = active
        stepStartDistance = distance
    }

    public func stepElapsed(active: Double) -> Double { max(0, active - stepStartActive) }
    public func stepDistance(distance: Double) -> Double { max(0, distance - stepStartDistance) }

    /// 0...1 through the current step, nil for open steps.
    public func progress(active: Double, distance: Double) -> Double? {
        guard let s = current else { return nil }
        switch s.goal {
        case .time(let d): return min(1, stepElapsed(active: active) / d)
        case .distance(let m): return min(1, stepDistance(distance: distance) / m)
        case .open: return nil
        }
    }

    public func remainingSeconds(active: Double) -> Double? {
        guard case .time(let d)? = current?.goal else { return nil }
        return max(0, d - stepElapsed(active: active))
    }

    public func remainingMetres(distance: Double) -> Double? {
        guard case .distance(let m)? = current?.goal else { return nil }
        return max(0, m - stepDistance(distance: distance))
    }

    /// Upcoming step changes that are predictable from time alone, as wall-clock dates.
    /// `index` is the step that starts there (steps.count = workout finished).
    public func timedBoundaries(active: Double, now: Date) -> [(date: Date, index: Int)] {
        var out: [(date: Date, index: Int)] = []
        var t = stepStartActive
        var i = index
        while i < steps.count, case .time(let d) = steps[i].goal {
            t += d
            i += 1
            out.append((now.addingTimeInterval(t - active), i))
        }
        return out
    }
}
