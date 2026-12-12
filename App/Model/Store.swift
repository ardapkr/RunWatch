import Foundation
import RunCore

/// Settings in UserDefaults as JSON. A value that fails to decode falls back to defaults instead of crashing.
enum Persist {
    static func load<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// Runs live in Documents/Runs/<id>/ as meta.json + log.ndjson (+ run.tcx on export).
/// Documents is visible in the Files app (On My iPhone › RunWatch), which doubles as a backup path.
final class RunStore {
    let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Runs", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    func dir(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func logURL(_ id: String) -> URL { dir(id).appendingPathComponent("log.ndjson") }
    func metaURL(_ id: String) -> URL { dir(id).appendingPathComponent("meta.json") }
    func tcxURL(_ id: String, name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return dir(id).appendingPathComponent("\(id) \(safe).tcx")
    }

    func create(_ meta: RunMeta) throws {
        try FileManager.default.createDirectory(at: dir(meta.id), withIntermediateDirectories: true)
        try save(meta)
    }

    func save(_ meta: RunMeta) throws {
        try RunMeta.encoder.encode(meta).write(to: metaURL(meta.id), options: .atomic)
    }

    func load(_ id: String) -> RunMeta? {
        guard let data = try? Data(contentsOf: metaURL(id)) else { return nil }
        return try? RunMeta.decoder.decode(RunMeta.self, from: data)
    }

    func list() -> [RunMeta] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return ids.compactMap { load($0) }.sorted { $0.start > $1.start }
    }

    /// Rewrites a run's log (after merging imported heart rate). Written to a side file first, so a crash keeps the old log.
    func replaceLog(_ id: String, with events: [LogEvent]) throws {
        let temp = dir(id).appendingPathComponent("log.new")
        try? FileManager.default.removeItem(at: temp)
        let w = try RunLogWriter(url: temp)
        for e in events { try w.append(e) }
        w.close()
        _ = try FileManager.default.replaceItemAt(logURL(id), withItemAt: temp)
    }

    func events(_ id: String) -> [LogEvent] { (try? RunLogReader.read(logURL(id))) ?? [] }

    /// Moves the run folder to the trash when iOS offers one, otherwise deletes it. The UI confirms first.
    func delete(_ id: String) {
        let url = dir(id)
        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { try? FileManager.default.removeItem(at: url) }
    }
}
