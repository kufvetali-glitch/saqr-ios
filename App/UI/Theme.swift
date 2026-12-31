import SwiftUI

/// The look of a classic download manager: plain grey faces, white tables, native-like controls.
struct Palette {
    let ground, card, line, soft, ink, mute, bad, off, accent, onAccent, sel, btn, btnLine, seg: Color
    let bar: LinearGradient, chrome, onChrome: Color, tinted, dark: Bool
    static let fill = LinearGradient(colors: [Color(0x8BE58F), Color(0x17B82F), Color(0x06A021)], startPoint: .top, endPoint: .bottom)

    init(dark: Bool, chrome n: Int) {
        self.dark = dark; tinted = n != 0
        ink = Color(dark ? 0xF2F2F2 : 0x111111)
        chrome = tinted ? Color(n) : Color(dark ? 0x333333 : 0xF4F6F9)
        onChrome = tinted ? Color.on(n) : ink
        let g = tinted ? [Color(n), Color(n)] : dark ? [Color(0x3A3A3A), Color(0x2D2D2D)] : [Color(0xFDFDFD), Color(0xF1F4F8), Color(0xE0E7EF)]
        bar = LinearGradient(colors: g, startPoint: .top, endPoint: .bottom)
        if dark {
            ground = Color(0x2B2B2B); card = Color(0x1F1F1F); line = Color(0x454545); soft = Color(0x363636); mute = Color(0xB4B4B4); bad = Color(0xFF8F84); off = Color(0x444444)
            accent = Color(0x6CB8FF); onAccent = Color(0x06243D); sel = Color(0x0B4A78); btn = Color(0x3A3A3A); btnLine = Color(0x6A6A6A); seg = Color(0x4C9BF5)
        } else {
            ground = Color(0xF0F0F0); card = .white; line = Color(0xD0D0D0); soft = Color(0xE5E5E5); mute = Color(0x5A5A5A); bad = Color(0xB3140C); off = Color(0xE6E6E6)
            accent = Color(0x0067C0); onAccent = .white; sel = Color(0xCCE8FF); btn = Color(0xFDFDFD); btnLine = Color(0xADADAD); seg = Color(0x1F6FD0)
        }
    }
}

extension Color {
    init(_ rgb: Int) { self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, opacity: 1) }
    static func bright(_ rgb: Int) -> Double {
        func c(_ s: Int) -> Double { let v = Double(rgb >> s & 255) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * c(16) + 0.7152 * c(8) + 0.0722 * c(0)
    }
    static func on(_ rgb: Int) -> Color { let l = bright(rgb); return 1.05 / (l + 0.05) >= (l + 0.05) / 0.056 ? .white : Color(0x101010) }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette(dark: false, chrome: 0) }
extension EnvironmentValues { var pal: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } } }

extension Font {
    static func plex(_ s: CGFloat, bold: Bool = false) -> Font { .custom(bold ? "IBMPlexSansArabic-SemiBold" : "IBMPlexSansArabic-Regular", size: s, relativeTo: .body) }
    static let base = plex(15), small = plex(14), note = plex(13), tiny = plex(12.5), head = plex(15, bold: true), large = plex(17, bold: true)
}

// ---- words ----

/// Numbers and units keep their left-to-right order inside Arabic sentences.
func ltr(_ s: String) -> String { "\u{2066}\(s)\u{2069}" }
private func size(_ n: Int64) -> String {
    var v = Double(n), i = 0
    while v >= 1024 && i < 4 { v /= 1024; i += 1 }
    return String(format: v < 10 && i > 1 ? "%.2f" : v < 100 && i > 0 ? "%.1f" : "%.0f", v) + " " + ["B", "KB", "MB", "GB", "TB"][i]
}
/// "تقرير 2026.pdf" would otherwise show its ending first.
func shownName(_ t: String) -> String { t.replacingOccurrences(of: #"(\S*[A-Za-z0-9]\.[A-Za-z0-9]{2,4})$"#, with: "\u{2066}$1\u{2069}", options: .regularExpression) }
func bytes(_ n: Int64) -> String { n <= 0 ? "" : ltr(size(n)) }
func rate(_ n: Int64) -> String { n <= 0 ? "" : ltr(size(n) + "/s") }
func clockText(_ s: Int) -> String { s <= 0 ? "" : ltr(s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)) }
private let stamp: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy/MM/dd HH:mm"; return f }()
func dateText(_ d: Date) -> String { ltr(stamp.string(from: d)) }
func place(_ folder: String) -> String { (["الملفات", "صقر"] + folder.split(separator: "/").map(String.init)).joined(separator: " / ") }

extension Job {
    var note: String { !desc.isEmpty ? desc : !uploader.isEmpty ? uploader : Links.siteName(url) }
    var stateText: String {
        switch state {
        case .queued: return stage == .offline ? "ينتظر الاتصال" : "في الانتظار"
        case .paused: return "متوقف مؤقتاً"
        case .done: return "مكتمل"
        case .error: return error ?? "تعذّر التحميل"
        case .active:
            switch stage { case .start: return "يتصل بالخادم"; case .video: return "يحمّل الفيديو"; case .process: return "يدمج الصوت والصورة"; case .save: return "يحفظ الملف"; default: return "يحمّل" }
        }
    }
    var status: String {
        if state == .error { return "خطأ" }
        if state == .paused { return percent > 0 ? "متوقف " + ltr("\(Int(percent))%") : "متوقف" }
        return state == .active && !busy ? ltr(String(format: "%.2f%%", percent)) : stateText
    }
    var needsBrowser: Bool { state == .error && (error ?? "").contains("المتصفح داخل صقر") }
}
extension Category { var art: String { "t_c_" + rawValue } }
