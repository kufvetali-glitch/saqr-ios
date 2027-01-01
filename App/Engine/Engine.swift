import CryptoKit
import Foundation
import WebKit

struct EngineError: Error { let shown: String; var detail: String }

/// yt-dlp and FFmpeg's libraries, both running inside the app.
final class Engine: @unchecked Sendable {
    private static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private static let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    private let home = support.appendingPathComponent("ytdlp").path
    private let lock = NSLock()
    private var starting: Task<String, Error>?
    private var cache: [String: (Date, VideoInfo)] = [:]

    fileprivate static let watchLock = NSLock()
    fileprivate static var watchers: [String: (Int64, Int64) -> Bool] = [:]

    /// Python and the scripts of video sites need a deeper stack than Swift's own threads have.
    private static func deep<T: Sendable>(_ f: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            let t = Thread { c.resume(with: Result(catching: f)) }
            t.stackSize = 32 << 20; t.qualityOfService = .userInitiated; t.start()
        }
    }

    private static func call(_ q: Obj) async throws -> Any {
        let d = try JSONSerialization.data(withJSONObject: q), s = String(decoding: d, as: UTF8.self)
        let a = try await deep { () -> Data in
            guard let p = saqr_python_call(s) else { return Data() }
            defer { free(p) }
            return Data(bytes: p, count: strlen(p))
        }
        guard let o = try JSONSerialization.jsonObject(with: a) as? Obj else { throw EngineError(shown: Explain.message(""), detail: "bad answer") }
        if let e = o.str("error") { throw EngineError(shown: Explain.message(e), detail: e.swap("; please report this issue.*", "")) }
        return o["ok"] ?? NSNull()
    }

    /// The first run unpacks yt-dlp. Later runs return at once.
    @discardableResult func ensure() async throws -> String {
        let t: Task<String, Error> = lock.hold {
            if let s = starting { return s }
            let home = home
            let n = Task { () -> String in
                let r = Bundle.main.resourcePath!, pyc = Engine.caches.appendingPathComponent("py").path
                saqr_on_progress = { id, a, b in
                    guard let id else { return false }
                    let f = Engine.watchLock.hold { Engine.watchers[String(cString: id)] }
                    return f?(a, b) ?? true
                }
                let bad = try await Engine.deep { () -> String? in saqr_python_start(r + "/python", r + "/engine", pyc).map { let s = String(cString: $0); free($0); return s } }
                if let bad { throw EngineError(shown: "تعذّر تجهيز محرك الفيديو. أعد تشغيل صقر.", detail: bad) }
                return try await Engine.call(["op": "start", "home": home]) as? String ?? ""
            }
            starting = n
            return n
        }
        return try await t.value
    }

    #if DEBUG
    func challenge() async throws -> Any { try await ensure(); return try await Engine.call(["op": "challenge", "cache": Engine.caches.path]) }
    #endif

    func version() async -> String { (try? await ensure()) == nil ? "" : ((try? await Engine.call(["op": "version"])) as? String ?? "") }

    /// Cookies of a site the person signed in to inside Saqr's browser.
    @MainActor private static func cookies(_ url: String) async -> URL? {
        let d = Links.cookieDomain(url)
        let l = await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { let c = $0.domain.trimmingCharacters(in: ["."]); return c == d || c.hasSuffix("." + d) || d.hasSuffix("." + c) }
        if l.isEmpty { return nil }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (try? Links.cookieFile(l).write(to: f, atomically: true, encoding: .utf8)) == nil ? nil : f
    }

    /// Reads what a link holds. An answer is kept for a while, so a download that follows starts at once.
    func read(_ url: String, fresh: Bool = false) async throws -> VideoInfo {
        if !fresh, let (t, i) = lock.hold({ cache[url] }), Date().timeIntervalSince(t) < 3600 { return i }
        var v: VideoInfo
        do { v = try await extract(url) } catch let e as EngineError {
            // A fresh engine fixes most failures, because sites change often.
            if e.detail.matches("login|sign in|private|resolve|timed out|404|unavailable|bot|DRM|certificate|connect") { throw e }
            guard (try? await update(force: false)) == true else { throw e }
            v = try await extract(url)
        }
        lock.hold { if cache.count > 40 { cache = [:] }; cache[url] = (Date(), v) }
        return v
    }

    private func extract(_ url: String) async throws -> VideoInfo {
        try await ensure()
        let ck = Links.site(url) == "youtube" ? nil : await Engine.cookies(url)
        defer { if let ck { try? FileManager.default.removeItem(at: ck) } }
        let o = try await Engine.call(["op": "read", "url": url, "cache": Engine.caches.appendingPathComponent("yt").path, "playlist": Links.isOnlyPlaylist(url), "cookies": ck?.path ?? ""])
        guard let info = o as? Obj else { throw EngineError(shown: Explain.message("no video"), detail: "no video") }
        return Formats.read(info)
    }

    func readPlaylist(_ url: String) async throws -> VideoInfo {
        try await read(url.groups("[?&]list=([^&#]+)").map { "https://www.youtube.com/playlist?list=" + $0[1] } ?? url)
    }

    /// For streams that come in fragments, which yt-dlp joins itself. `progress` returns true to stop.
    func fetch(_ url: String, _ info: Obj, _ plan: Plan, _ dir: URL, connections: Int, limitKB: Int, progress: @escaping (Int64, Int64) -> Bool) async throws -> [URL] {
        try await ensure()
        let id = UUID().uuidString
        Engine.watchLock.hold { Engine.watchers[id] = progress }
        let ck = Links.site(url) == "youtube" ? nil : await Engine.cookies(url)
        defer { Engine.watchLock.hold { Engine.watchers[id] = nil }; if let ck { try? FileManager.default.removeItem(at: ck) } }
        let o = try await Engine.call(["op": "fetch", "id": id, "info": info, "formats": plan.streams.map(\.id), "dir": dir.path, "connections": connections, "limitKB": limitKB,
            "cache": Engine.caches.appendingPathComponent("yt").path, "cookies": ck?.path ?? ""]) as? Obj ?? [:]
        if o.flag("cancelled") { throw Stopped() }
        return (o["files"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }
    }

    // ---- joining and converting ----

    private static func media(_ f: @escaping @Sendable (UnsafeMutablePointer<CChar>, Int32) -> Int32) async throws {
        let e = try await deep { () -> String? in
            var b = [CChar](repeating: 0, count: 300)
            return f(&b, 300) == 0 ? nil : String(cString: b)
        }
        if let e { throw EngineError(shown: e.contains("No space left") ? "ذاكرة الهاتف ممتلئة. وفّر مساحة ثم أعد المحاولة." : "تعذّر تجهيز الملف النهائي.", detail: e) }
    }
    func join(_ video: URL, _ audio: URL?, _ out: URL, title: String, artist: String) async throws {
        try await Engine.media { saqr_mux(video.path, audio?.path, out.path, title, artist, $0, $1) }
    }
    func sound(_ file: URL, _ out: URL, mode: Int, title: String, artist: String) async throws {
        try await Engine.media { saqr_audio(file.path, out.path, Int32(mode), title, artist, $0, $1) }
    }

    // ---- updates ----

    /// Gets the newest yt-dlp from its own project page and checks it against the published hash. Returns true if it changed.
    @discardableResult func update(force: Bool) async throws -> Bool {
        let d = UserDefaults.standard, now = Date().timeIntervalSince1970
        if !force && now - d.double(forKey: "checked") < 6 * 3600 { return false }
        try await ensure()
        func get(_ u: String) async throws -> Data {
            let (b, r) = try await URLSession.shared.data(from: URL(string: u)!)
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return b
        }
        guard let tag = (try JSONSerialization.jsonObject(with: await get("https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")) as? Obj)?.str("tag_name"), tag.matches(#"^[\d.]+$"#) else { throw URLError(.cannotParseResponse) }
        d.set(now, forKey: "checked")
        if tag == (await version()) { return false }
        let root = "https://github.com/yt-dlp/yt-dlp/releases/download/\(tag)/"
        let sums = String(decoding: try await get(root + "SHA2-256SUMS"), as: UTF8.self)
        guard let want = sums.split(separator: "\n").first(where: { $0.hasSuffix(" yt-dlp") })?.prefix(64).lowercased() else { throw URLError(.cannotParseResponse) }
        let file = try await get(root + "yt-dlp")
        guard SHA256.hash(data: file).map({ String(format: "%02x", $0) }).joined() == want else { throw URLError(.cannotDecodeContentData) }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("engine.zip"); try file.write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        _ = try await Engine.call(["op": "install", "home": home, "version": tag, "file": f.path])
        lock.hold { cache = [:] }
        return true
    }

    /// Unpacks and compiles everything ahead of the first link.
    func warm() async { if (try? await ensure()) != nil { _ = try? await update(force: false) } }
}

extension WKHTTPCookieStore {
    @MainActor func allCookies() async -> [HTTPCookie] { await withCheckedContinuation { c in getAllCookies { c.resume(returning: $0) } } }
}
