import SwiftUI

enum Sheet {
    case add, video(String), choose(String), batch(String), file(Offer), progress(String), done(String), delete([String]), clear, options(Int), help, about
    struct Offer { let url: String; var name: String?; var ua = ""; var referrer = ""; var cookie: String? }
}
enum Part: CaseIterable { case all, open, done
    var label: String { self == .all ? "كل التحميلات" : self == .open ? "غير مكتملة" : "مكتملة" }
    func has(_ j: Job) -> Bool { self == .all || (j.state == .done) == (self == .done) }
}
enum Col: CaseIterable { case name, size, status, left, rate, date, desc
    var label: String { ["اسم الملف", "الحجم", "الحالة", "الوقت المتبقي", "معدل النقل", "تاريخ الإضافة", "الوصف"][Col.allCases.firstIndex(of: self)!] }
    var width: CGFloat { [0, 78, 92, 100, 98, 140, 170][Col.allCases.firstIndex(of: self)!] }
}

/// Shared by the screens: what is picked, which window is open, and the commands that need more than the list itself.
@MainActor final class Act: ObservableObject {
    let m: Manager
    @Published var sheet: (id: Int, what: Sheet)?
    @Published var browsing = false
    @Published var browserUsed = false
    @Published var visit: String?
    @Published var toast: String?
    @Published var preview: URL?
    @Published var picked: Set<String> = []
    @Published var many = false
    @Published var unfolded: String?
    @Published var part = Part.all
    @Published var kind: Category?
    @Published var sort: Col?
    @Published var down = false
    @Published var query: String?
    private var n = 0, hush: Task<Void, Never>?
    init(_ m: Manager) { self.m = m }

    func open(_ s: Sheet) { n += 1; sheet = (n, s) }
    func close() { sheet = nil }
    func say(_ t: String) { toast = t; UIAccessibility.post(notification: .announcement, argument: t); hush?.cancel(); hush = Task { try? await Task.sleep(nanoseconds: 3_500_000_000); if !Task.isCancelled { toast = nil } } }
    func go(browser: Bool) { if browser { browserUsed = true }; browsing = browser; UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
    func browse(_ u: String) { visit = u; go(browser: true) }

    /// False when the text holds no link.
    @discardableResult func add(_ text: String) -> Bool {
        var l = Links.extract(text)
        if l.isEmpty, text.contains("/"), let a = Links.address(text) { l = [a] } // "youtu.be/x" typed by hand
        guard let f = l.first else { return false }
        if l.count > 1 { open(.batch(l.joined(separator: "\n"))) }
        else if Links.site(f) != nil { open(.video(f)) }
        else if Links.looksLikeFile(f) && Links.ext(f.before("?")) != "m3u8" { open(.file(.init(url: f))) }
        else { open(.choose(f)) }
        return true
    }
    /// Shows a download that was just added.
    func added(_ j: Job?) { guard let j else { return }; picked = [j.id]; many = false; unfolded = j.id; part = .all; kind = nil; query = nil; go(browser: false) }
    func again(_ l: [Job]) { added(l.compactMap { m.again($0.id) }.last) }

    func main(_ j: Job) {
        switch j.state {
        case .active, .queued: m.pause(j.id)
        case .paused, .error: m.resume(j.id)
        case .done: if let f = there(j) { if QL.can(f) { preview = f } else { say("هذا النوع يحتاج تطبيقاً آخر، مثل VLC. اختره من القائمة."); share([f]) } }
        }
    }
    func there(_ j: Job) -> URL? { if let f = j.file, FileManager.default.fileExists(atPath: f.path) { return f }; say("الملف لم يعد موجوداً في مكانه."); return nil }
    func share(_ items: [Any]) {
        guard var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
        while let p = top.presentedViewController { top = p }
        let v = UIActivityViewController(activityItems: items, applicationActivities: nil)
        v.popoverPresentationController?.sourceView = top.view; v.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(v, animated: true)
    }
    func share(_ j: Job) { if let f = there(j) { share([f]) } }
    func photos(_ j: Job) { Task { say(await m.toPhotos(j) ?? "حُفظ في تطبيق الصور.") } }
    /// Opens Saqr's folder in the Files app.
    func folder(_ j: Job? = nil) {
        let d = j?.file?.deletingLastPathComponent() ?? Disk.documents
        guard var c = URLComponents(url: d, resolvingAgainstBaseURL: false) else { return }
        c.scheme = "shareddocuments"
        if let u = c.url { UIApplication.shared.open(u) { ok in if !ok { self.say("تجد الملفات في تطبيق «الملفات» داخل مجلد «صقر».") } } }
    }
}
