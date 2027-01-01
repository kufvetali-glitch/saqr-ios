import QuickLook
import SwiftUI
import VideoToolbox

@main struct SaqrApp: App {
    @StateObject private var m: Manager
    @StateObject private var act: Act
    init() {
        Formats.av1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        let m = Manager(); _m = StateObject(wrappedValue: m); _act = StateObject(wrappedValue: Act(m))
        #if DEBUG
        Demo.apply(m)
        #endif
        Task { await m.engine.warm() }
    }
    var body: some Scene { WindowGroup { Root().environmentObject(m).environmentObject(act) } }
}

enum QL { static func can(_ u: URL) -> Bool { QLPreviewController.canPreview(u as NSURL) && !["mkv", "webm", "flv", "avi", "wmv", "ogg", "opus"].contains(u.pathExtension.lowercased()) } }

struct Root: View {
    @EnvironmentObject var m: Manager
    @EnvironmentObject var act: Act
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let s = m.settings, dark = s.theme == .system ? scheme == .dark : s.theme == .dark, p = Palette(dark: dark, chrome: s.chrome)
        ZStack {
            MainScreen().opacity(act.browsing ? 0 : 1).allowsHitTesting(!act.browsing).accessibilityHidden(act.browsing || act.sheet != nil)
            // The browser keeps its page while the list is open, and costs nothing until first used.
            if act.browserUsed { BrowserScreen().opacity(act.browsing ? 1 : 0).allowsHitTesting(act.browsing).accessibilityHidden(!act.browsing || act.sheet != nil) }
            if let w = act.sheet {
                Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }.accessibilityHidden(true)
                SheetHost(s: w.what).id(w.id)
            }
            if let t = act.toast {
                VStack { Spacer(); Text(t).font(.base).foregroundColor(p.card).padding(.horizontal, 16).padding(.vertical, 12).background(p.ink).clipShape(RoundedRectangle(cornerRadius: 4)).padding(.horizontal, 16).padding(.bottom, 44) }.onTapGesture { act.toast = nil }.transition(.opacity)
            }
        }
        .environment(\.pal, p).environment(\.layoutDirection, .rightToLeft).environment(\.locale, Locale(identifier: "ar@numbers=latn"))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .preferredColorScheme(s.theme == .system ? nil : dark ? .dark : .light)
        .quickLookPreview($act.preview)
        .onOpenURL { u in
            // saqr://add?text=... comes from the share sheet.
            let t = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "text" }?.value ?? ""
            if !act.add(t) { act.say("لا يوجد رابط في ما شاركته.") }
        }
        .onChange(of: phase) { v in if v == .active { m.pump() } else { m.persist() } }
        // Says that a download finished, unless something else is open or still arriving.
        .onReceive(m.ended) { j in if j.state == .done, m.settings.doneWindow, act.sheet == nil, !act.browsing, phase != .background, !m.jobs.contains(where: \.running) { act.open(.done(j.id)) } }
        #if DEBUG
        .onAppear { Demo.open(act) }
        #endif
    }
}

#if DEBUG
/// Fills the list and opens windows for the test pictures. Not in the version people install.
@MainActor enum Demo {
    static let args = ProcessInfo.processInfo.arguments
    static func value(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    static func apply(_ m: Manager) {
        if let c = value("-chrome"), let n = Int(c, radix: 16) { m.change { $0.chrome = n } }
        if let t = value("-theme"), let v = ThemeMode(rawValue: t) { m.change { $0.theme = v } }
        guard args.contains("-demo") else { if args.contains("-selftest") { Task { await test(m) } }; return }
        let y = "https://www.youtube.com/watch?v=a", mb: Int64 = 1 << 20
        var l = [
            Job(id: "1", url: y, video: true, title: "رحلة إلى القمر: وثائقي كامل", category: .video, state: .active, done: 393 * mb, total: 610 * mb, uploader: "قناة الفضاء", height: 1080, speed: 24_850_000, connections: 20, stage: .video),
            Job(id: "2", url: "https://www.instagram.com/reel/x/", video: true, title: "Video by travel.world", category: .video),
            Job(id: "3", url: "https://releases.ubuntu.com/ubuntu-26.04-desktop-amd64.iso", video: false, title: "ubuntu-26.04-desktop-amd64.iso", category: .apps, state: .paused, done: 1860 * mb, total: 5816 * mb),
            Job(id: "4", url: "https://www.instagram.com/p/y/", video: true, title: "منشور خاص", category: .video, state: .error, error: Explain.message("login"), detail: "ERROR: [Instagram] y: login required"),
            Job(id: "5", url: y, video: true, preset: "mp3", title: "سورة الكهف", category: .audio, state: .done, done: 46 * mb, total: 46 * mb, duration: 1800, path: "موسيقى/سورة الكهف.mp3"),
            Job(id: "6", url: "https://example.com/r.pdf", video: false, title: "التقرير السنوي 2026.pdf", category: .docs, state: .done, done: 3_400_000, total: 3_400_000, path: "مستندات/التقرير السنوي 2026.pdf"),
        ]
        l[0].pieces = (0..<48).map { $0 < 28 ? 1 : $0 % 3 == 0 ? 0.6 : 0 }; l[0].speeds = (0..<40).map { 20_000_000 + Int64($0 % 9) * 900_000 }
        m.demo(l)
    }
    static func open(_ act: Act) {
        switch value("-open") {
        case "add": act.open(.add); case "video": act.open(.video(value("-url") ?? "")); case "file": act.open(.file(.init(url: value("-url") ?? ""))); case "options": act.open(.options(Int(value("-tab") ?? "") ?? 0))
        case "progress": act.open(.progress("1")); case "done": act.open(.done("5")); case "delete": act.open(.delete(["6"])); case "help": act.open(.help); case "about": act.open(.about); case "batch": act.open(.batch("https://youtu.be/a\nhttps://a.com/b.zip"))
        case "browser": act.go(browser: true); case "row": act.picked = ["1"]; act.unfolded = "1"; default: break
        }
    }
    /// Reads real pages with the engine inside the app and writes down how it went.
    static func test(_ m: Manager) async {
        var log: [String] = []
        func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: Disk.documents.appendingPathComponent("selftest.txt"), atomically: true, encoding: .utf8) }
        var t = Date(); func took() -> String { defer { t = Date() }; return String(format: "%.1fs", Date().timeIntervalSince(t)) }
        do { say("engine \(try await m.engine.ensure()) \(took())") } catch { say("engine FAIL \(error)") }
        do { say("challenge \(try await m.engine.challenge()) \(took())") } catch { say("challenge FAIL \(error)") }
        for u in (value("-urls") ?? "").split(separator: ",").map(String.init) {
            do { let v = try await m.engine.read(u, fresh: true); let p = Formats.plan(v.json, "best"); say("read \(u) \(took()) | \(v.title) | \(v.qualities.map(\.preset)) | \(p?.streams.map { "\($0.id) \($0.ext) direct=\($0.direct)" } ?? [])") } catch { say("read FAIL \(u) \(took()) \(error)") }
        }
        say("end")
    }
}
#endif
