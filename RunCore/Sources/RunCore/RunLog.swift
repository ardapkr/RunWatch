import Foundation

/// One raw thing that happened during a run. The run log is an append-only list of these (one JSON object per line),
/// and every number the app shows is derived from it. That makes runs crash-safe, replayable and re-analysable.
public struct LogEvent: Codable, Equatable {
    public enum Kind: String, Codable {
        case start, pause, resume, skip, end   // controls
        case hr, gps, steps, alt               // sensors
        case step, alert, note                 // what the app did (for analysis and the Lab screen)
    }

    public var t: Date
    public var k: Kind
    public var hr: Int?
    public var rr: [Double]?
    public var lat: Double?
    public var lon: Double?
    public var acc: Double?
    public var spd: Double?
    public var ele: Double?
    public var steps: Int?
    public var pdist: Double?
    public var cad: Double?
    public var alt: Double?
    public var i: Int?
    public var text: String?

    public init(_ k: Kind, at t: Date) {
        self.k = k
        self.t = t
    }

    public static func heartRate(_ bpm: Int, rr: [Double] = [], at t: Date) -> LogEvent {
        var e = LogEvent(.hr, at: t)
        e.hr = bpm
        if !rr.isEmpty { e.rr = rr }
        return e
    }

    public static func fix(lat: Double, lon: Double, accuracy: Double, speed: Double?, elevation: Double?, at t: Date) -> LogEvent {
        var e = LogEvent(.gps, at: t)
        e.lat = lat; e.lon = lon; e.acc = accuracy; e.spd = speed; e.ele = elevation
        return e
    }

    public static func pedometer(steps: Int, distance: Double?, cadence: Double?, at t: Date) -> LogEvent {
        var e = LogEvent(.steps, at: t)
        e.steps = steps; e.pdist = distance; e.cad = cadence
        return e
    }

    public static func altitude(_ relative: Double, at t: Date) -> LogEvent {
        var e = LogEvent(.alt, at: t)
        e.alt = relative
        return e
    }

    public static func marker(_ k: Kind, index: Int? = nil, text: String? = nil, at t: Date) -> LogEvent {
        var e = LogEvent(k, at: t)
        e.i = index; e.text = text
        return e
    }
}

public final class RunLogWriter {
    private let handle: FileHandle
    private let encoder: JSONEncoder

    /// Appends to `url`, creating it if needed. Files get the default protection class, so writes keep working
    /// while the phone is locked in the running belt.
    public init(url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        // After a crash the file may end mid-line; start on a fresh line so the next event isn't lost with it.
        var needsNewline = false
        let reader = try FileHandle(forReadingFrom: url)
        let size = try reader.seekToEnd()
        if size > 0 {
            try reader.seek(toOffset: size - 1)
            needsNewline = try reader.read(upToCount: 1) != Data([0x0A])
        }
        try reader.close()
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        if needsNewline { try handle.write(contentsOf: Data([0x0A])) }
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
    }

    public func append(_ event: LogEvent) throws {
        var data = try encoder.encode(event)
        data.append(0x0A)
        try handle.write(contentsOf: data)
    }

    public func close() {
        try? handle.synchronize()
        try? handle.close()
    }
}

public enum RunLogReader {
    public static func decode(_ data: Data) -> [LogEvent] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var out: [LogEvent] = []
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            // A line torn by a crash mid-write is skipped instead of losing the whole run.
            if let e = try? decoder.decode(LogEvent.self, from: Data(line)) { out.append(e) }
        }
        return out
    }

    public static func read(_ url: URL) throws -> [LogEvent] { decode(try Data(contentsOf: url)) }
}

public struct TreadmillEntry: Codable, Equatable {
    public var speedKmh: Double?
    public var inclinePercent: Double?
    public var distanceKm: Double?
    public init(speedKmh: Double? = nil, inclinePercent: Double? = nil, distanceKm: Double? = nil) {
        self.speedKmh = speedKmh; self.inclinePercent = inclinePercent; self.distanceKm = distanceKm
    }
}

/// Small per-run record (meta.json next to log.ndjson). History screens read only these.
public struct RunMeta: Codable, Equatable, Identifiable {
    public var id: String
    public var start: Date
    public var end: Date?
    public var mode: RunMode
    public var workoutName: String
    public var workoutText: String
    public var planDayID: String?
    public var profile: Profile
    public var treadmill: TreadmillEntry?
    public var summary: RunSummary?
    public var stravaActivityID: Int?
    public var replayOf: String?
    /// true: heart rate streamed live from the band (broadcast mode). false: the band stayed linked to
    /// Huawei Health to show alerts, and heart rate comes from Apple Health after the run. nil: older runs (live).
    public var liveHeartRate: Bool?

    public init(id: String, start: Date, mode: RunMode, workoutName: String, workoutText: String,
                planDayID: String? = nil, profile: Profile) {
        self.id = id; self.start = start; self.mode = mode; self.workoutName = workoutName
        self.workoutText = workoutText; self.planDayID = planDayID; self.profile = profile
    }

    /// File-system friendly, sortable id: 20261210-071503.
    public static func makeID(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let p = Fmt.pad2
        return "\(c.year ?? 0)\(p(c.month ?? 0))\(p(c.day ?? 0))-\(p(c.hour ?? 0))\(p(c.minute ?? 0))\(p(c.second ?? 0))"
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
