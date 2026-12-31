import Foundation

enum JobState: String, Codable { case queued, active, paused, done, error }
enum Stage: String, Codable { case none, start, video, file, process, save, offline }
enum ThemeMode: String, Codable { case system, light, dark }

struct Job: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    let url: String; let video: Bool; var preset = "best"
    var title: String; var name = ""; var category = Category.other
    var state = JobState.queued; var done: Int64 = 0; var total: Int64 = 0
    var error: String?; var detail: String?
    var uploader = ""; var duration = 0; var height = 0
    var added = Date(); var path: String? // Inside Documents: the folder above it changes with every app update.
    var referrer = ""; var ua = ""; var desc = ""
    // What is only true while it runs.
    var speed: Int64 = 0, connections = 0, stage = Stage.none, pieces: [Float]?, speeds: [Int64] = []

    var percent: Double { state == .done ? 100 : total > 0 ? min(99.9, max(0, Double(done) * 100 / Double(total))) : 0 }
    var eta: Int { speed > 0 && total > done ? Int((total - done) / speed) : 0 }
    var busy: Bool { state == .active && ([.start, .process, .save].contains(stage) || total <= 0) }
    var file: URL? { path.map { Disk.documents.appendingPathComponent($0) } }
    var folder: String { path.map { ($0 as NSString).deletingLastPathComponent } ?? "" }
    var running: Bool { state == .active || state == .queued }
    var waiting: Bool { state == .paused || state == .error }

    mutating func rest() { speed = 0; connections = 0; stage = .none; pieces = nil }
}

struct Settings: Codable, Equatable {
    var maxActive = 3, connections = 16, limitKB = 0, wifiOnly = false
    var sortFolders = true, notify = true, quality = "best", photos = false, background = true
    var theme = ThemeMode.system, chrome = 0 // The colour of the bars; 0 is the plain grey-blue.
    var doneWindow = true
}

enum Disk {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let base: URL = {
        var u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("saqr")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v)
        return u
    }()
    static func dir(_ n: String) -> URL { let u = base.appendingPathComponent(n); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    static let work = dir("work"), thumbs = dir("thumbs")

    static var free: Int64 {
        let v = try? base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 { return n }
        return Int64(v?.volumeAvailableCapacity ?? Int.max / 2)
    }

    /// Fields added by a later version keep their usual value.
    static func load<T: Codable>(_ name: String, over base: T) -> T {
        guard let d = try? Data(contentsOf: self.base.appendingPathComponent(name)), let saved = try? JSONSerialization.jsonObject(with: d) as? Obj,
              let e = try? JSONEncoder().encode(base), let all = try? JSONSerialization.jsonObject(with: e) as? Obj,
              let m = try? JSONSerialization.data(withJSONObject: all.merging(saved) { $1 }) else { return base }
        return (try? JSONDecoder().decode(T.self, from: m)) ?? base
    }
    static func save<T: Encodable>(_ v: T, _ name: String) { try? JSONEncoder().encode(v).write(to: base.appendingPathComponent(name), options: .atomic) }

    /// Moves a finished file into the folder that the Files app shows. Returns its path inside Documents.
    static func keep(_ file: URL, _ name: String, _ c: Category, sort: Bool) throws -> String {
        let dir = sort ? documents.appendingPathComponent(c.label) : documents
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let e = Links.ext(name).isEmpty ? "" : "." + name.components(separatedBy: ".").last!
        var n = name, i = 1
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(n).path) { n = "\(name.dropLast(e.count)) (\(i))\(e)"; i += 1 }
        try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent(n))
        return sort ? c.label + "/" + n : n
    }
}
