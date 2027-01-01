import SwiftUI

struct SheetHost: View {
    @EnvironmentObject var act: Act
    let s: Sheet
    var body: some View {
        switch s {
        case .add: AddWin()
        case .video(let u): VideoWin(url: u)
        case .choose(let u): ChooseWin(url: u)
        case .batch(let t): BatchWin(text: t)
        case .file(let o): FileWin(o: o)
        case .progress(let id): ProgressWin(id: id)
        case .done(let id): DoneWin(id: id)
        case .delete(let ids): DeleteWin(ids: ids)
        case .clear: ClearWin()
        case .options(let t): OptionsWin(tab: t)
        case .help: HelpWin()
        case .about: AboutWin()
        }
    }
}

private struct AddWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @State private var text = ""; @State private var wrong = false
    private func go() { wrong = !act.add(text) }
    var body: some View {
        Win(title: "إدخال رابط جديد للتحميل", close: act.close) { Btn("موافق", main: true, go).disabled(text.trimmed.isEmpty); Btn("إلغاء", act.close) } content: {
            Text("الرابط")
            Field(text: $text, hint: ltr("https://"), latin: true, label: "الرابط", go: go).onChange(of: text) { _ in wrong = false }
            if wrong { Text("هذا ليس رابطاً. انسخ الرابط كاملاً من زر «مشاركة» ثم الصقه.").font(.small).foregroundColor(p.bad) }
            Btn("لصق من الحافظة") { if let t = UIPasteboard.general.string?.trimmed, !t.isEmpty { text = t; if !Links.extract(t).isEmpty { go() } } else { act.say("لم تنسخ رابطاً بعد.") } }
            Text("فيديو من يوتيوب أو إنستقرام أو غيرهما، أو رابط أي ملف.").font(.note).foregroundColor(p.mute)
        }
    }
}

private struct FileWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let o: Sheet.Offer
    @State private var name = ""
    @State private var desc = ""
    @State private var size: Int64 = 0
    @State private var touched = false
    private func add(_ later: Bool) { act.close(); act.added(m.addFile(o.url, name: touched || o.name != nil || size > 0 ? name : nil, ua: o.ua, referrer: o.referrer, cookie: o.cookie, desc: desc, later: later)) }
    var body: some View {
        let c = Category.of(name)
        Win(title: "معلومات ملف التحميل", close: act.close) { Btn("بدء التحميل", main: true) { add(false) }; Btn("لاحقاً") { add(true) }; Btn("إلغاء", act.close) } content: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) { Text("الرابط").foregroundColor(p.mute); Text(ltr(o.url)).font(.small).foregroundColor(p.accent).lineLimit(2); Text("الفئة: \(c.label)") }.frame(maxWidth: .infinity, alignment: .leading)
                VStack { Image(c.art).resizable().frame(width: 52, height: 52); Text(size > 0 ? bytes(size) : "حجم غير معروف").font(.note).multilineTextAlignment(.center) }.frame(width: 96)
            }
            Text("حفظ باسم"); Field(text: Binding(get: { name }, set: { name = $0; touched = true }), hint: "يحدده الموقع", label: "حفظ باسم")
            Text("الوصف"); Field(text: $desc, hint: "اختياري", label: "الوصف")
        }
        .onAppear { name = Links.safe(o.name ?? ""); if name.isEmpty { name = Links.nameFromUrl(o.url) } }
        .task { // One byte is enough to learn the size and the name.
            guard let u = Links.make(o.url) else { return }
            var q = URLRequest(url: u, timeoutInterval: 15); q.httpShouldHandleCookies = false
            q.setValue("bytes=0-0", forHTTPHeaderField: "Range"); q.setValue(o.ua.isEmpty ? Manager.safari : o.ua, forHTTPHeaderField: "User-Agent")
            if !o.referrer.isEmpty { q.setValue(o.referrer, forHTTPHeaderField: "Referer") }
            if let c = o.cookie { q.setValue(c, forHTTPHeaderField: "Cookie") }
            guard let (s, r) = try? await URLSession.shared.bytes(for: q), let h = r as? HTTPURLResponse else { return }
            s.task.cancel()
            guard (200...299).contains(h.statusCode) else { return }
            size = h.value(forHTTPHeaderField: "Content-Range").flatMap { $0.after("/") }.flatMap { Int64($0) } ?? (h.statusCode == 200 ? max(0, h.expectedContentLength) : 0)
            if !touched, o.name == nil {
                if let n = Links.nameFromDisposition(h.value(forHTTPHeaderField: "Content-Disposition")) { name = n }
                else if Links.ext(name).isEmpty, let e = Links.extForMime(h.value(forHTTPHeaderField: "Content-Type")) { name = (name.isEmpty ? Links.host(o.url) : name) + "." + e }
            }
        }
    }
}

let usualQualities = ["best", "1080", "720", "480", "mp3", "m4a"]

/// Every quality on its own line, sound alone after the video ones.
private struct Qualities: View {
    @Environment(\.pal) private var p
    let options: [(String, String)], picked: String, pick: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let (v, note) = options[i], on = v == picked
                Button { pick(v) } label: {
                    HStack(spacing: 10) {
                        Image(v == "mp3" || v == "m4a" ? "t_c_audio" : "t_c_video").resizable().frame(width: 20, height: 20)
                        Text(Formats.name(v)).lineLimit(1); Spacer(); Text(note.isEmpty && v == "best" ? "أعلى دقة" : note).font(.note).foregroundColor(p.mute).lineLimit(1)
                    }.padding(.horizontal, 12).frame(height: 44).background(on ? p.sel : p.card).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.border(p.btnLine)
    }
}

private struct VideoWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let url: String
    @State private var whole: Bool
    @State private var info: VideoInfo?
    @State private var error: String?
    @State private var detail = ""
    @State private var preset = "best"
    init(url: String) { self.url = url; _whole = State(initialValue: Links.isOnlyPlaylist(url)) }

    private var options: [(String, String)] {
        guard let i = info, !i.isList, !i.qualities.isEmpty else { return usualQualities.map { ($0, "") } }
        return [("best", "")] + i.qualities.map { ($0.preset, [bytes($0.size), $0.playable ? "" : "يحتاج VLC"].filter { !$0.isEmpty }.joined(separator: "، ")) } + (i.hasAudio ? [("mp3", ""), ("m4a", bytes(i.audioSize))] : [])
    }
    var body: some View {
        let o = options, chosen = o.contains { $0.0 == preset } ? preset : "best", i = info
        let add = { (later: Bool) in
            m.change { $0.quality = chosen }; act.close(); act.go(browser: false)
            if let i, i.isList { for v in i.items { m.addVideo(v.url, chosen, title: v.title, thumb: v.thumbnail, duration: v.duration, uploader: i.uploader, info: v.json, later: later) } }
            else { act.added(m.addVideo(url, chosen, title: i?.title, thumb: i?.thumbnail, duration: i?.duration ?? 0, uploader: i?.uploader ?? "", later: later)) }
        }
        Win(title: "معلومات الفيديو", close: act.close) { Btn(i?.isList == true ? "تحميل الكل" : "بدء التحميل", main: true) { add(false) }; Btn("لاحقاً") { add(true) }; Btn("إلغاء", act.close) } content: {
            HStack(spacing: 12) {
                ZStack { p.off; if let t = i?.thumbnail, let u = URL(string: t) { AsyncImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.clear } } else { Image(systemName: "play.rectangle").font(.system(size: 22)).foregroundColor(p.mute) } }
                    .frame(width: 128, height: 72).clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(i?.title ?? (error != nil ? "تعذّرت قراءة الرابط" : "يقرأ معلومات الفيديو…")).font(.head).lineLimit(3)
                    Text(i.map { v in [v.uploader, v.isList ? "عدد المقاطع: \(v.items.count)" : clockText(v.duration)].filter { !$0.isEmpty }.joined(separator: "، ") } ?? Links.siteName(url)).font(.note).foregroundColor(p.mute).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if i == nil && error == nil { ProgressView().progressViewStyle(.linear).tint(p.accent) }
            if let error { Text(error).foregroundColor(p.bad); if !detail.isEmpty { Text(ltr(String(detail.prefix(200)))).font(.note).foregroundColor(p.mute).textSelection(.enabled) } }
            if Links.isPlaylist(url) && !Links.isOnlyPlaylist(url) { Check("القائمة كاملة", whole) { whole = $0 } }
            Text("الجودة"); Qualities(options: o, picked: chosen) { preset = $0 }
        }
        .onAppear { preset = m.settings.quality }
        .task(id: whole) {
            info = nil; error = nil; detail = ""
            do { let v = whole ? try await m.engine.readPlaylist(url) : try await m.engine.read(url); if !Task.isCancelled { info = v } }
            catch { if Task.isCancelled { return }; if let e = error as? EngineError { self.error = e.shown; detail = e.detail } else { self.error = "تعذّرت قراءة الرابط. أعد المحاولة." } }
        }
    }
}

private struct ChooseWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    let url: String
    var body: some View {
        Win(title: "نوع التحميل", close: act.close) { Btn("إلغاء", act.close) } content: {
            Text("ماذا يوجد في هذا الرابط؟"); Text(ltr(url)).font(.small).foregroundColor(p.accent).lineLimit(3)
            Btn("فيديو داخل الصفحة", main: true, wide: true) { act.open(.video(url)) }
            Btn("ملف للتحميل", wide: true) { act.open(.file(.init(url: url))) }
        }
    }
}

private struct BatchWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    @State var text: String
    @State private var preset = "best"
    var body: some View {
        let urls = Links.extract(text), videos = urls.filter { Links.site($0) != nil }.count
        let add = { (later: Bool) in for u in urls { if Links.site(u) != nil { m.addVideo(u, preset, later: later) } else { m.addFile(u, later: later) } }; act.close(); act.go(browser: false) }
        Win(title: "إضافة مجموعة تحميلات", close: act.close) { Btn("تحميل الكل", main: true) { add(false) }.disabled(urls.isEmpty); Btn("لاحقاً") { add(true) }.disabled(urls.isEmpty); Btn("إلغاء", act.close) } content: {
            Text("الصق الروابط، كل رابط في سطر.")
            Field(text: $text, latin: true, lines: 5, label: "الروابط")
            Text("عدد الروابط: \(urls.count)" + (videos > 0 ? "، منها \(videos) فيديو" : "")).foregroundColor(p.mute)
            if videos > 0 { Combo(label: "جودة الفيديو", options: usualQualities.map { ($0, Formats.name($0)) }, value: preset) { preset = $0 } }
        }.onAppear { preset = m.settings.quality }
    }
}

/// What a download is doing now, or where its file went. Used in its own window and under its line in the table.
struct Status: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    let j: Job; var inTable = false
    @State private var more = false
    var body: some View {
        Text(ltr(j.url)).font(.small).foregroundColor(p.accent).lineLimit(1)
        if j.state == .error {
            Text(j.error ?? "").foregroundColor(p.bad).textSelection(.enabled)
            if let d = j.detail { Text(ltr(String(d.prefix(300)))).font(.note).foregroundColor(p.mute).textSelection(.enabled) }
        } else { Fact("الحالة", j.stateText, j.running ? p.accent : nil) }
        Fact("حجم الملف", bytes(j.total))
        if j.state != .done {
            if j.done > 0 { Fact("المحمّل", bytes(j.done) + (j.total > 0 ? " " + ltr(String(format: "(%.2f%%)", j.percent)) : "")) }
            if j.state == .active { Fact("معدل النقل", rate(j.speed)); Fact("الوقت المتبقي", clockText(j.eta)) }
            Bar(fraction: j.percent / 100)
        } else {
            Fact("الجودة", !j.video ? "" : j.height > 0 ? ltr("\(j.height)p") : Formats.name(j.preset)); Fact("المدة", clockText(j.duration)); Fact("محفوظ في", place(j.folder))
        }
        Group { Fact("الوصف", j.desc); Fact("المصدر", j.uploader.isEmpty ? Links.siteName(j.url) : j.uploader); Fact("تاريخ الإضافة", dateText(j.added)) }
        if more && j.state == .active {
            Text("أجزاء الملف التي وصلت، عبر \(j.connections) اتصالاً").font(.note)
            if let l = j.pieces { Segments(pieces: l) }
            if j.speeds.count > 2 { Spark(v: j.speeds) }
        }
        Flow {
            if j.state == .done {
                Btn("فتح", main: true) { act.main(j) }
                if j.category == .video || j.category == .image { Btn("حفظ في الصور") { act.photos(j) } }
                Btn("مشاركة") { act.share(j) }; Btn("فتح المجلد") { act.folder(j) }
            } else if j.needsBrowser {
                Btn("فتح الموقع لتسجيل الدخول", main: true) { act.close(); act.browse(j.url) }; Btn("إعادة المحاولة") { act.main(j) }
            } else { Btn(j.running ? "إيقاف مؤقت" : j.state == .error ? "إعادة المحاولة" : "استئناف", main: true) { act.main(j) } }
            if j.state == .active && !j.busy { Btn(more ? "إخفاء التفاصيل" : "إظهار التفاصيل") { more.toggle() } }
            if inTable { Btn("حذف") { act.open(.delete([j.id])) } }
        }
    }
}

private struct ProgressWin: View {
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let id: String
    @State private var tab = 0
    var body: some View {
        if let j = m.find(id) {
            Win(title: (j.state == .done || j.percent <= 0 ? "" : ltr("\(Int(j.percent))%") + " ") + shownName(j.title), close: act.close) { Btn("إغلاق", act.close) } content: {
                if j.state == .done { Status(j: j) }
                else {
                    Tabbed(names: ["حالة التحميل", "محدد السرعة", "عند الاكتمال"], at: $tab) {
                        if tab == 0 { Status(j: j) } else if tab == 1 { LimitOptions() } else { DoneOptions() }
                    }
                }
            }
        } else { Color.clear.onAppear(perform: act.close) }
    }
}

struct LimitOptions: View {
    @EnvironmentObject var m: Manager
    var body: some View {
        let k = m.settings.limitKB
        Check("استخدام محدد السرعة", k > 0, hint: "يُطبّق على كل التحميلات معاً") { on in m.change { $0.limitKB = on ? 1024 : 0 } }
        if k > 0 { Combo(label: "أقصى سرعة", options: Set([256, 512, 1024, 2048, 5120, 10240, k]).sorted().map { ($0, rate(Int64($0) * 1024)) }, value: k) { v in m.change { $0.limitKB = v } } }
    }
}
struct DoneOptions: View {
    @EnvironmentObject var m: Manager
    var body: some View {
        let s = m.settings
        Check("حفظ الفيديو والصور في تطبيق الصور", s.photos, hint: "إضافة إلى نسخة مجلد صقر") { v in m.change { $0.photos = v } }
        Check("إظهار نافذة اكتمال التحميل", s.doneWindow) { v in m.change { $0.doneWindow = v } }
        Check("إشعار عند اكتمال التحميل", s.notify) { v in m.change { $0.notify = v } }
    }
}

private struct DoneWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let id: String
    var body: some View {
        if let j = m.find(id) {
            Win(title: "اكتمل التحميل", close: act.close) {
                Btn("فتح", main: true) { act.close(); act.main(j) }
                if j.category == .video || j.category == .image { Btn("حفظ في الصور") { act.close(); act.photos(j) } }
                Btn("مشاركة") { act.close(); act.share(j) }; Btn("إغلاق", act.close)
            } content: {
                HStack(spacing: 12) { Image("t_done").resizable().frame(width: 44, height: 44); VStack(alignment: .leading) { Text(shownName(j.title)).font(.head).lineLimit(3); Text("حُمّل \(bytes(j.total))").foregroundColor(p.mute) } }
                Fact("محفوظ في", place(j.folder))
                Check("لا تُظهر هذه النافذة مرة أخرى", !m.settings.doneWindow) { v in m.change { $0.doneWindow = !v } }
            }
        } else { Color.clear.onAppear(perform: act.close) }
    }
}

private struct DeleteWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let ids: [String]
    @State private var files = false
    var body: some View {
        let l = ids.compactMap(m.find)
        Win(title: "تأكيد الحذف", close: act.close) {
            Btn("نعم", main: true) { l.forEach { m.remove($0.id, file: files && $0.state == .done) }; act.picked = []; act.many = false; act.close() }; Btn("لا", act.close)
        } content: {
            Text(l.count == 1 ? "هل تريد حذف هذا التحميل من القائمة؟" : "هل تريد حذف التحميلات المحددة من القائمة؟ عددها \(l.count).")
            if l.count == 1 { Text(shownName(l[0].title)).foregroundColor(p.mute).lineLimit(3) }
            if l.contains(where: { $0.state != .done }) { Text("سيُحذف الجزء المحمّل من الملفات التي لم تكتمل.").foregroundColor(p.mute) }
            if l.contains(where: { $0.state == .done }) { Check("حذف الملفات المكتملة من الهاتف أيضاً", files) { files = $0 } }
        }
    }
}

private struct ClearWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    var body: some View {
        Win(title: "تأكيد", close: act.close) { Btn("نعم", main: true) { m.clearDone(); act.close() }; Btn("لا", act.close) } content: {
            Text("هل تريد إزالة كل التحميلات المكتملة من القائمة؟"); Text("تبقى الملفات نفسها على هاتفك.").foregroundColor(p.mute)
        }
    }
}

private struct HelpWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    private let l = [
        ("أسرع طريقة", "في يوتيوب أو إنستقرام اضغط «مشاركة» واختر صقر من التطبيقات. إن لم يظهر فانسخ الرابط والصقه هنا."),
        ("أين الملفات؟", "في تطبيق «الملفات»، ثم «على الـ iPhone»، ثم «صقر». وزر «حفظ في الصور» ينسخ الفيديو إلى تطبيق الصور."),
        ("الجدول", "المس تحميلاً لتحدده ثم استخدم أزرار الشريط، أو المسه مطولاً لترى كل الأوامر."),
        ("حسابات خاصة", "افتح الموقع من زر «المتصفح» وسجّل الدخول، ثم حمّل ما يظهر لك."),
        ("انقطع الاتصال؟", "يكمل صقر من حيث توقف، ولا يبدأ من جديد."),
    ]
    var body: some View {
        Win(title: "طريقة الاستخدام", close: act.close) { Btn("فهمت", main: true, act.close) } content: {
            Steps().padding(.vertical, 6)
            ForEach(l.indices, id: \.self) { i in VStack(alignment: .leading, spacing: 1) { Text(l[i].0).font(.head); Text(l[i].1).font(.small).foregroundColor(p.mute) } }
        }
    }
}

private struct AboutWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @State private var version = ""
    var body: some View {
        Win(title: "حول صقر", close: act.close) { Btn("موافق", main: true, act.close) } content: {
            HStack(spacing: 14) {
                Image("logo").resizable().frame(width: 84, height: 84)
                VStack(alignment: .leading) { Text("صقر").font(.plex(20, bold: true)); Text("الإصدار " + ltr(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")); if !version.isEmpty { Text("محرك الفيديو " + ltr(version)).font(.small).foregroundColor(p.mute) } }
            }
            Text("مبني على yt-dlp وFFmpeg وLAME وPython. حمّل فقط ما يحق لك تحميله.").font(.small).foregroundColor(p.mute)
        }.task { version = await act.m.engine.version() }
    }
}
