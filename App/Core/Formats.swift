import Foundation

typealias Obj = [String: Any]
extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String? { self[k] as? String }
    func num(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue ?? (self[k] as? Double) ?? (self[k] as? Int).map(Double.init) }
    func flag(_ k: String) -> Bool { (self[k] as? Bool) ?? false }
    func list(_ k: String) -> [Obj] { (self[k] as? [Any])?.compactMap { $0 as? Obj } ?? [] }
}

/// One stream the engine can fetch.
struct Stream { let id, url, ext: String; let headers: [String: String]; let size: Int64; let vcodec, acodec: String; let direct: Bool
    var aac: Bool { acodec.hasPrefix("mp4a") || acodec.hasPrefix("aac") }
}
struct Quality { let preset: String; let height: Int; let size: Int64; let playable: Bool }
struct Item { let title, url: String; let thumbnail: String?; let duration: Int; let json: Obj? }
struct VideoInfo {
    var title, uploader: String; var thumbnail: String?; let duration: Int
    var qualities: [Quality] = []; var audioSize: Int64 = 0; var hasAudio = true; var items: [Item] = []; let json: Obj
    var isList: Bool { !items.isEmpty }
}
/// What to download for one video: streams to fetch and how to join them.
struct Plan { let streams: [Stream]; let audioOnly: String?; let height: Int; var playable = true; var viaEngine = false
    var direct: Bool { !viaEngine && streams.allSatisfy(\.direct) }
    var size: Int64 { streams.allSatisfy { $0.size > 0 } ? streams.reduce(0) { $0 + $1.size } : 0 }
}

enum Formats {
    static let presets = ["best", "2160", "1440", "1080", "720", "480", "360", "mp3", "m4a"]
    static func name(_ p: String) -> String { p == "best" ? "أفضل جودة" : p == "mp3" ? "صوت MP3" : p == "m4a" ? "صوت M4A" : p + "p" }
    /// Newer iPhones decode AV1. Set at launch.
    static var av1 = false

    private static func codec(_ f: Obj, _ k: String) -> String { f.str(k).flatMap { $0 == "none" ? nil : $0 } ?? "" }
    // yt-dlp leaves a codec out when it does not know it, and writes "none" when the stream has no such track.
    private static func hasVideo(_ f: Obj) -> Bool { f.str("vcodec") != "none" && f.str("resolution") != "audio only" }
    private static func hasAudio(_ f: Obj) -> Bool { f.str("acodec") != "none" }
    private static func size(_ f: Obj) -> Int64 { Int64(f.num("filesize") ?? f.num("filesize_approx") ?? 0) }
    /// The smaller side, so 1080 also means 1080x1920 for reels and shorts.
    private static func side(_ f: Obj) -> Int {
        let h = Int(f.num("height") ?? 0), w = f.num("width").map { Int($0) } ?? h
        return h == 0 ? w : min(w, h)
    }
    /// What the iPhone's own player and the Photos app accept. VP9 and WebM need another player such as VLC.
    private static func playable(_ f: Obj) -> Bool {
        let c = codec(f, "vcodec")
        if ["avc", "h264", "hvc", "hev", "h265"].contains(where: c.hasPrefix) { return true }
        if c.hasPrefix("av01") { return av1 && f.str("ext") != "webm" }
        return c.isEmpty && ["mp4", "m4v", "mov"].contains(f.str("ext") ?? "mp4") // An AVI or MPEG file says nothing about its codec and never plays.
    }
    private static func usable(_ info: Obj) -> [Obj] {
        var all = info.list("formats")
        if all.isEmpty, info.str("url") != nil, info.str("_type") != "url" { all = [info] }
        return all.filter { $0.str("url") != nil && !$0.flag("has_drm") && $0.str("ext") != "mhtml" && (hasVideo($0) || hasAudio($0)) }
    }
    private static func direct(_ f: Obj) -> Bool { ["https", "http"].contains(f.str("protocol") ?? "https") && !(f["fragments"] is [Any]) }

    private static func rank(_ f: Obj) -> [Double] {
        let c = codec(f, "vcodec")
        return [Double(side(f)), playable(f) ? 1 : 0, (f.str("dynamic_range") ?? "SDR") == "SDR" ? 1 : 0, (f.num("fps") ?? 0) > 32 ? 1 : 0, direct(f) ? 1 : 0,
            c.hasPrefix("avc") || c.hasPrefix("h264") ? 3 : c.isEmpty ? 2 : c.hasPrefix("h") ? 1 : 0, hasAudio(f) ? 1 : 0, f.num("tbr") ?? f.num("vbr") ?? 0, Double(size(f))]
    }
    private static func rankAudio(_ f: Obj, _ aac: Bool) -> [Double] {
        let c = codec(f, "acodec")
        return [f.num("language_preference") ?? -1, (f.str("format_id") ?? "").contains("drc") ? 0 : 1, direct(f) ? 1 : 0,
            aac && (c.hasPrefix("mp4a") || c.hasPrefix("aac")) ? 1 : 0, f.num("abr") ?? f.num("tbr") ?? 0, Double(size(f))]
    }
    private static func top(_ l: [Obj], _ by: (Obj) -> [Double]) -> Obj? { l.max { by($0).lexicographicallyPrecedes(by($1)) } }

    static func plan(_ info: Obj, _ preset: String) -> Plan? {
        let all = usable(info), audios = all.filter { !hasVideo($0) }
        if preset == "mp3" || preset == "m4a" {
            guard let a = top(audios, { rankAudio($0, preset == "m4a") }) ?? all.filter(hasAudio).min(by: { rank($0).lexicographicallyPrecedes(rank($1)) }) else { return nil }
            return Plan(streams: [stream(a, info)], audioOnly: preset, height: 0)
        }
        var videos = all.filter(hasVideo)
        if videos.isEmpty { return top(audios, { rankAudio($0, true) }).map { Plan(streams: [stream($0, info)], audioOnly: "m4a", height: 0) } }
        if let limit = Int(preset) {
            let fit = videos.filter { Double(side($0)) <= Double(limit) * 1.05 }
            if !fit.isEmpty { videos = fit } else if let low = videos.map(side).min() { videos = videos.filter { side($0) == low } }
        } else {
            let fine = videos.filter(playable) // "Best" means the best this phone can show.
            if !fine.isEmpty { videos = fine }
        }
        guard let v = top(videos, rank) else { return nil }
        let audio = hasAudio(v) ? nil : top(audios, { rankAudio($0, true) })
        return Plan(streams: [v, audio].compactMap { $0 }.map { stream($0, info) }, audioOnly: nil, height: side(v), playable: playable(v))
    }

    private static func stream(_ f: Obj, _ info: Obj) -> Stream {
        var h: [String: String] = [:]
        for (k, v) in (f["http_headers"] ?? info["http_headers"]) as? Obj ?? [:] where k.lowercased() != "accept-encoding" { if let s = v as? String { h[k] = s } }
        if let c = cookieHeader(f.str("cookies")) { h["Cookie"] = c }
        return Stream(id: f.str("format_id") ?? "0", url: f.str("url") ?? "", ext: f.str("ext") ?? "mp4", headers: h, size: size(f), vcodec: codec(f, "vcodec"), acodec: codec(f, "acodec"), direct: direct(f))
    }

    private static let attrs: Set<String> = ["domain", "path", "expires", "max-age", "secure", "httponly", "samesite", "version", "port", "comment", "discard"]
    /// yt-dlp writes cookies as "a=b; Domain=.x; Path=/; Secure; c=d; ...". Only the names and values go into the header.
    static func cookieHeader(_ raw: String?) -> String? {
        let l = (raw ?? "").split(separator: ";").map { String($0).trimmed }.filter { $0.contains("=") && !attrs.contains($0.before("=").trimmed.lowercased()) }
        return l.isEmpty ? nil : l.joined(separator: "; ")
    }

    private static func thumb(_ o: Obj) -> String? {
        let all = o.list("thumbnails").compactMap { $0.str("url") }
        return (o.str("thumbnail") ?? all.last).flatMap { $0.hasPrefix("http") ? $0 : nil }
    }

    static func read(_ info: Obj) -> VideoInfo {
        var base = VideoInfo(title: info.str("title") ?? info.str("id") ?? "فيديو", uploader: info.str("uploader") ?? info.str("channel") ?? "", thumbnail: thumb(info), duration: Int(info.num("duration") ?? 0), json: info)
        if info.str("_type") == "playlist" || info["entries"] is [Any] {
            let entries = info.list("entries")
            // An Instagram post with one clip is a list of one.
            if entries.count == 1, !usable(entries[0]).isEmpty {
                var one = read(entries[0])
                if one.title.isEmpty { one.title = base.title }
                if one.uploader.isEmpty { one.uploader = base.uploader }
                one.thumbnail = one.thumbnail ?? base.thumbnail
                return one
            }
            base.items = entries.enumerated().compactMap { i, e in
                guard let url = e.str("webpage_url") ?? e.str("url") ?? info.str("webpage_url"), !["[Private video]", "[Deleted video]"].contains(e.str("title") ?? "") else { return nil }
                return Item(title: e.str("title") ?? "\(base.title) \(i + 1)", url: url, thumbnail: thumb(e), duration: Int(e.num("duration") ?? 0), json: usable(e).isEmpty ? nil : e)
            }
            base.thumbnail = base.thumbnail ?? base.items.lazy.compactMap(\.thumbnail).first
            return base
        }
        let all = usable(info), sides = all.filter(hasVideo).map { Double(side($0)) }
        base.qualities = [2160, 1440, 1080, 720, 480, 360].compactMap { h in
            let d = Double(h)
            guard sides.contains(where: { $0 > (h == 360 ? 0 : d * 0.8) && $0 <= d * 1.05 }) else { return nil }
            return plan(info, "\(h)").map { Quality(preset: "\(h)", height: $0.height, size: $0.size, playable: $0.playable) }
        }
        base.audioSize = plan(info, "m4a")?.size ?? 0
        base.hasAudio = all.contains(where: hasAudio)
        return base
    }
}

enum Explain {
    private static let rules: [(String, String)] = [
        ("DRM", "هذا الفيديو محمي بنظام DRM ولا يمكن تحميله."),
        ("Sign in to confirm your age|age.restricted", "الفيديو مقيّد بالعمر ولا يتيحه يوتيوب بلا تسجيل دخول."),
        ("not a bot", "يوتيوب يشك في اتصالك ويطلب التحقق. بدّل بين الواي فاي وبيانات الجوال ثم أعد المحاولة."),
        ("login|log in|sign in|cookies|empty media response|rate-limit reached", "الموقع يطلب تسجيل الدخول. ادخل إلى حسابك من زر المتصفح داخل صقر ثم أعد المحاولة."),
        ("private", "هذا المحتوى خاص. لا يمكن تحميله إلا من حساب يستطيع مشاهدته."),
        ("not available in your country|geo.?restrict", "الفيديو غير متاح في بلدك."),
        ("HTTP Error 429", "الموقع أوقف الطلبات مؤقتاً لكثرتها. انتظر بضع دقائق ثم أعد المحاولة."),
        ("HTTP Error 403", "رفض الموقع التحميل. حدّث محرك الفيديو من الخيارات ثم أعد المحاولة."),
        ("HTTP Error 404|unavailable|removed|does not exist", "المحتوى غير موجود أو حُذف."),
        ("Unsupported URL|no video", "لم يُعثر على فيديو في هذا الرابط."),
        ("No space left|ENOSPC", "ذاكرة الهاتف ممتلئة. وفّر مساحة ثم أعد المحاولة."),
        ("getaddrinfo|resolve host|timed out|timeout|Connection|Unable to download|Unable to connect|offline|network", "تعذّر الاتصال بالموقع. تحقق من الإنترنت ثم أعد المحاولة."),
    ]
    static func message(_ s: String) -> String { rules.first { s.matches($0.0) }?.1 ?? "تعذّر التحميل. حدّث محرك الفيديو من الخيارات ثم أعد المحاولة." }
}
