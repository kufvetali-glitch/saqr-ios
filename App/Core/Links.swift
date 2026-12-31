import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum Category: String, Codable, CaseIterable {
    case zip, docs, audio, apps, video, image, other

    var label: String {
        switch self {
        case .zip: return "ملفات مضغوطة"; case .docs: return "مستندات"; case .audio: return "موسيقى"; case .apps: return "برامج"
        case .video: return "فيديو"; case .image: return "صور"; case .other: return "عام"
        }
    }
    private static let ext: [(Category, Set<String>)] = [
        (.video, ["mp4", "mkv", "webm", "mov", "avi", "flv", "wmv", "m4v", "ts", "3gp", "mpg", "mpeg"]),
        (.audio, ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "wma"]),
        (.docs, ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "csv", "epub", "rtf", "odt"]),
        (.apps, ["ipa", "apk", "apks", "xapk", "exe", "msi", "msix", "iso", "img", "dmg", "deb", "jar"]),
        (.zip, ["zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "zst", "cab"]),
        (.image, ["jpg", "jpeg", "png", "gif", "webp", "bmp", "svg", "tif", "tiff", "psd", "heic"]),
    ]
    static func of(_ name: String) -> Category {
        let e = Links.ext(name)
        return ext.first { $0.1.contains(e) }?.0 ?? .other
    }
}

extension String {
    func matches(_ pattern: String) -> Bool { range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    /// The groups of the first match. A group that took no part is empty.
    func groups(_ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: self).map { String(self[$0]) } ?? "" }
    }
    func before(_ c: Character) -> String { firstIndex(of: c).map { String(self[..<$0]) } ?? self }
    func after(_ s: String) -> String? { range(of: s).map { String(self[$0.upperBound...]) } }
    func swap(_ pattern: String, _ with: String) -> String { replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive]) }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum Links {
    private static let hosts = ["youtube.com", "youtu.be", "youtube-nocookie.com", "instagram.com", "tiktok.com", "facebook.com", "fb.watch",
        "twitter.com", "x.com", "vimeo.com", "dailymotion.com", "reddit.com", "twitch.tv", "soundcloud.com", "snapchat.com", "pinterest.com"]
    private static let names = ["youtube": "يوتيوب", "instagram": "إنستقرام", "tiktok": "تيك توك", "facebook": "فيسبوك", "twitter": "إكس",
        "vimeo": "Vimeo", "dailymotion": "Dailymotion", "reddit": "Reddit", "twitch": "Twitch", "soundcloud": "SoundCloud", "snapchat": "سناب شات", "pinterest": "Pinterest"]

    static func host(_ url: String) -> String { url.trimmed.groups(#"^https?://(?:[^/?#@]*@)?([^/?#:]+)"#)?[1].lowercased() ?? "" }
    static func isValid(_ url: String) -> Bool { !host(url).isEmpty && make(url) != nil }

    /// Addresses copied from elsewhere often hold letters that a strict parser refuses.
    static func make(_ url: String) -> URL? {
        let u = url.trimmed
        if let r = URL(string: u), r.host != nil { return r }
        var ok = CharacterSet.urlFragmentAllowed; ok.insert(charactersIn: "#%[]")
        return u.addingPercentEncoding(withAllowedCharacters: ok).flatMap { URL(string: $0) }
    }

    static func extract(_ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"https?://[^\s<>"'،]+"#, options: .caseInsensitive) else { return [] }
        var seen = Set<String>()
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m -> String? in
            guard let r = Range(m.range, in: text) else { return nil }
            var s = String(text[r]); while let l = s.last, ".)]؛؟".contains(l) { s.removeLast() }
            return isValid(s) && seen.insert(s).inserted ? s : nil
        }
    }

    /// The address of a site, also when it was typed without https; nil for anything else.
    static func address(_ t: String) -> String? {
        let s = t.trimmed
        if s.matches("^https?://") { return s }
        if s.matches(#"^\d{1,3}(\.\d{1,3}){3}(:\d+)?([/?#]\S*)?$"#) { return "http://" + s } // A device at home, such as a router.
        if s.matches(#"^[\w-]+(\.[\w-]+)+(:\d+)?([/?#]\S*)?$"#) { return "https://" + s }
        return nil
    }

    private static func known(_ h: String) -> String? { hosts.first { h == $0 || h.hasSuffix("." + $0) } }
    static func site(_ url: String) -> String? {
        guard let d = known(host(url)) else { return nil }
        if d.hasPrefix("youtu") { return "youtube" }
        return d == "x.com" ? "twitter" : d == "fb.watch" ? "facebook" : d.before(".")
    }
    static func siteName(_ url: String) -> String { site(url).flatMap { names[$0] } ?? host(url).swap("^www\\.", "") }

    private static func path(_ url: String) -> String {
        let s = url.before("#").before("?").after("://") ?? ""
        return s.after("/") ?? ""
    }
    private static func has(_ url: String, _ p: String) -> Bool { url.before("#").matches("[?&]\(p)=") }

    /// True when the address is one video or post, not a feed or a profile. The browser shows its download button then.
    static func isVideoPage(_ url: String) -> Bool {
        let p = "/" + path(url), h = host(url)
        switch site(url) {
        case nil: return false
        case "youtube": return has(url, "v") || h == "youtu.be" && p.count > 1 || p.matches("^/(shorts|live|embed|playlist)\\b")
        case "instagram": return p.matches("/(p|reels?|tv|stories)/[^/]+")
        case "tiktok": return p.contains("/video/") || h.hasPrefix("v")
        case "facebook": return h == "fb.watch" || p.matches("/(videos|reel|watch|share)\\b")
        case "twitter": return p.contains("/status/")
        case "reddit": return p.contains("/comments/")
        case "snapchat": return p.contains("/spotlight/")
        case "pinterest": return p.contains("/pin/")
        default: return p.count > 1
        }
    }
    static func isPlaylist(_ url: String) -> Bool { site(url) == "youtube" && (has(url, "list") || path(url).matches("^(playlist|@|channel/|c/)")) }
    /// A playlist address that names no single video.
    static func isOnlyPlaylist(_ url: String) -> Bool { isPlaylist(url) && !has(url, "v") && host(url) != "youtu.be" }

    static func ext(_ name: String) -> String {
        guard let i = name.lastIndex(of: ".") else { return "" }
        let e = name[name.index(after: i)...].lowercased()
        return (1...8).contains(e.count) && e.allSatisfy { $0.isLetter || $0.isNumber } ? e : ""
    }
    /// An address whose last part is clearly a file name.
    static func looksLikeFile(_ url: String) -> Bool {
        let e = ext(path(url).components(separatedBy: "/").last ?? "")
        return (2...5).contains(e.count) && !["html", "htm", "php", "asp", "aspx", "jsp"].contains(e)
    }
    static func nameFromUrl(_ url: String) -> String {
        let l = path(url).components(separatedBy: "/").last ?? ""
        return safe(l.removingPercentEncoding ?? l)
    }

    /// A name every disk accepts and that can never leave its folder.
    static func safe(_ raw: String) -> String {
        var s = raw.split(whereSeparator: { "/\\".contains($0) }).last.map(String.init) ?? ""
        s = s.swap("[\\u0000-\\u001f\\u007f<>:\"|?*\\u200e\\u200f\\u202a-\\u202e\\u2066-\\u2069]", "_").trimmed
        while s.hasPrefix(".") { s.removeFirst() }
        while let l = s.last, l == "." || l == " " { s.removeLast() }
        // The file system counts bytes, and an Arabic letter takes two.
        let n = ext(s).count, e = n == 0 ? "" : String(s.suffix(n + 1))
        var stem = String(s.dropLast(e.count))
        while (stem + e).utf8.count > 200 { stem.removeLast() }
        while stem.last == " " { stem.removeLast() }
        return stem + e
    }
    /// A title turned into a file name. Slashes are kept visible instead of cutting the title.
    static func fromTitle(_ t: String) -> String {
        let s = safe(t.swap("[/\\\\]", "-").replacingOccurrences(of: "\n", with: " "))
        return s.isEmpty ? "video" : s
    }

    static func nameFromDisposition(_ header: String?) -> String? {
        guard let h = header else { return nil }
        if let g = h.groups(#"filename\*\s*=\s*([\w-]*)'[^']*'([^;]+)"#) {
            let v = g[2].trimmed.trimmingCharacters(in: ["\""])
            if let d = v.removingPercentEncoding { let n = safe(d); if !n.isEmpty { return n } }
        }
        guard let g = h.groups(#"filename\s*=\s*(?:"((?:\\.|[^"\\])*)"|([^;]+))"#) else { return nil }
        var v = (g[1].isEmpty ? g[2] : g[1]).swap(#"\\(.)"#, "$1").trimmed
        if v.contains("%"), let d = v.removingPercentEncoding { v = d }
        // Header bytes arrive as Latin-1. Many servers put raw UTF-8 there.
        if v.unicodeScalars.contains(where: { (0x80...0xff).contains($0.value) }), let b = v.data(using: .isoLatin1), let u = String(data: b, encoding: .utf8) { v = u }
        let n = safe(v)
        return n.isEmpty ? nil : n
    }

    private static let mime = ["video/mp4": "mp4", "video/webm": "webm", "video/quicktime": "mov", "video/x-matroska": "mkv", "audio/mpeg": "mp3", "audio/mp4": "m4a",
        "audio/ogg": "ogg", "audio/wav": "wav", "application/pdf": "pdf", "application/zip": "zip", "application/vnd.android.package-archive": "apk",
        "application/x-7z-compressed": "7z", "application/vnd.rar": "rar", "application/x-rar-compressed": "rar", "application/gzip": "gz",
        "image/jpeg": "jpg", "image/png": "png", "image/gif": "gif", "image/webp": "webp", "text/plain": "txt", "text/csv": "csv", "text/html": "html",
        "application/json": "json", "application/epub+zip": "epub", "application/msword": "doc",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
        "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx"]
    static func extForMime(_ t: String?) -> String? { t.flatMap { mime[$0.before(";").trimmed.lowercased()] } }

    static func cookieDomain(_ url: String) -> String { known(host(url)) ?? host(url).swap("^www\\.", "") }
    /// Netscape format, the one yt-dlp reads.
    static func cookieFile(_ list: [HTTPCookie]) -> String {
        func clean(_ s: String) -> String { s.swap("[\\t\\r\\n\\u0000]", "") }
        return "# Netscape HTTP Cookie File\n" + list.map { c in
            [c.domain, c.domain.hasPrefix(".") ? "TRUE" : "FALSE", c.path, c.isSecure ? "TRUE" : "FALSE", "\(Int(c.expiresDate?.timeIntervalSince1970 ?? 4102444800))", clean(c.name), clean(c.value)].joined(separator: "\t") + "\n"
        }.joined()
    }
}
