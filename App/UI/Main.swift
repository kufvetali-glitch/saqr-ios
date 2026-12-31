import SwiftUI

struct MainScreen: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    @State private var tree = false

    private var picked: [Job] { m.jobs.filter { act.picked.contains($0.id) } }
    private var shown: [Job] {
        let q = (act.query ?? "").trimmed
        let l = m.jobs.filter { act.part.has($0) && (act.kind == nil || $0.category == act.kind) && (q.isEmpty || $0.title.localizedCaseInsensitiveContains(q)) }
        guard let s = act.sort else { return l }
        let up = l.enumerated().sorted { a, b in
            let x = a.element, y = b.element, c: ComparisonResult
            func n<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame }
            switch s { case .name: c = x.title.localizedStandardCompare(y.title); case .size: c = n(x.total, y.total); case .status: c = n(x.percent, y.percent); case .left: c = n(x.eta, y.eta); case .rate: c = n(x.speed, y.speed); case .date: c = n(x.added, y.added); case .desc: c = x.note.localizedStandardCompare(y.note) }
            return c == .orderedSame ? a.offset < b.offset : (c == .orderedAscending) != act.down
        }
        return up.map(\.element)
    }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width >= 700
            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    VStack(spacing: 0) { Menus(picked: picked, shown: shown); Tools(picked: picked) }.background(p.bar.ignoresSafeArea(edges: [.top, .horizontal]))
                    p.line.frame(height: 1)
                    HStack(spacing: 0) {
                        if wide { Tree(close: nil).frame(width: 220); p.line.frame(width: 1) }
                        VStack(spacing: 0) {
                            if act.query != nil {
                                HStack(spacing: 8) { Field(text: Binding(get: { act.query ?? "" }, set: { act.query = $0 }), hint: "ابحث باسم الملف"); Btn("إغلاق") { act.query = nil } }.padding(8).background(p.ground)
                            }
                            if !wide { here }
                            if m.jobs.isEmpty { empty } else { Table(shown: shown, width: g.size.width - (wide ? 221 : 0)) }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(p.card)
                    }
                    p.line.frame(height: 1)
                    foot
                }
                if tree {
                    Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { tree = false }.accessibilityHidden(true)
                    Tree { tree = false }.frame(width: 286).transition(.move(edge: .leading))
                }
            }.animation(.easeOut(duration: 0.18), value: tree)
        }.background(p.ground.ignoresSafeArea()).font(.base).foregroundColor(p.ink)
    }

    private var here: some View {
        Button { tree = true } label: {
            HStack(spacing: 8) {
                Image(act.kind?.art ?? "t_folder_open").resizable().frame(width: 20, height: 20)
                Text([act.part != .all || act.kind == nil ? act.part.label : nil, act.kind?.label].compactMap { $0 }.joined(separator: "، ")).frame(maxWidth: .infinity, alignment: .leading)
                Text("الفئات").font(.note).foregroundColor(p.mute); Image(systemName: "chevron.down").font(.system(size: 13)).foregroundColor(p.mute)
            }.padding(.horizontal, 12).frame(height: 44).background(p.ground).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var empty: some View {
        ScrollView { VStack(spacing: 24) { Steps(); Btn("إضافة رابط", main: true, wide: true) { act.open(.add) } }.padding(24) }
    }
    private var foot: some View {
        let live = m.jobs.filter { $0.state == .active }, r = rate(live.reduce(0) { $0 + $1.speed })
        return HStack(spacing: 16) {
            Text(act.many ? "المحددة: \(picked.count)" : "التحميلات: \(m.jobs.count)")
            if !live.isEmpty { Text("الجارية: \(live.count)" + (r.isEmpty ? "" : "، السرعة: \(r)")) }
            Spacer()
            if act.many { Button("إنهاء التحديد") { act.many = false; act.picked = [] }.foregroundColor(p.accent).frame(minHeight: 44) }
        }.font(.note).padding(.horizontal, 12).frame(minHeight: 30).background(p.ground)
    }
}

/// What to do the first time. The moon fills as the steps go, the same way it fills while a file arrives.
struct Steps: View {
    @Environment(\.pal) private var p
    private let l: [(Double, String, String)] = [
        (0.22, "انسخ الرابط", "في يوتيوب أو إنستقرام اضغط «مشاركة» ثم «نسخ الرابط»."),
        (0.6, "أضفه إلى صقر", "اضغط «إضافة رابط» والصقه، ثم اختر الجودة."),
        (1, "افتح الملف", "المس اسمه مرتين، أو المس السهم بجانبه لترى التفاصيل."),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(l.indices, id: \.self) { i in
                HStack(spacing: 16) {
                    Moon(fraction: l[i].0).frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 2) { Text(l[i].1).font(.head); Text(l[i].2).font(.small).foregroundColor(p.mute).fixedSize(horizontal: false, vertical: true) }
                    Spacer(minLength: 0)
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

// ---- menus and toolbar ----

private struct Menus: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let picked: [Job], shown: [Job]

    private func head(_ t: String) -> some View { Text(t).font(.base).foregroundColor(p.onChrome).padding(.horizontal, 9).frame(height: 44).contentShape(Rectangle()) }
    @ViewBuilder private func pick(_ t: String, _ on: Bool, _ f: @escaping () -> Void) -> some View { Button(action: f) { if on { Label(t, systemImage: "checkmark") } else { Text(t) } } }

    var body: some View {
        let one = picked.count == 1 ? picked[0] : nil, s = m.settings
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                Image("logo").resizable().frame(width: 30, height: 30).padding(.trailing, 6).accessibilityLabel("صقر")
                Menu {
                    Button("إضافة تحميل جديد…") { act.open(.add) }
                    Button("إضافة مجموعة تحميلات…") { act.open(.batch("")) }
                    Button("إضافة مجموعة من الحافظة") { act.open(.batch(UIPasteboard.general.string ?? "")) }
                    Divider()
                    Button("تصدير الروابط…") { act.share([(picked.count > 1 ? picked : m.jobs).map(\.url).joined(separator: "\n")]) }.disabled(m.jobs.isEmpty)
                } label: { head("المهام") }
                Menu {
                    Button("فتح") { if let one { act.main(one) } }.disabled(one?.state != .done)
                    Button("فتح المجلد") { act.folder(one) }
                    Divider()
                    Button("تحميل الآن") { picked.filter(\.waiting).forEach { m.resume($0.id) } }.disabled(!picked.contains(where: \.waiting))
                    Button("إيقاف التحميل") { picked.forEach { m.pause($0.id) } }.disabled(!picked.contains(where: \.running))
                    Button("إعادة التحميل من البداية") { act.again(picked) }.disabled(picked.isEmpty)
                    Button("حذف") { act.open(.delete(picked.map(\.id))) }.disabled(picked.isEmpty)
                    Divider()
                    Button("خصائص") { if let one { act.open(.progress(one.id)) } }.disabled(one == nil)
                } label: { head("ملف") }
                Menu {
                    Button("إيقاف الكل") { m.pauseAll() }.disabled(!m.jobs.contains(where: \.running))
                    Button("استئناف الكل") { m.resumeAll() }.disabled(!m.jobs.contains { $0.state == .paused })
                    Button("حذف كل المكتملة") { act.open(.clear) }.disabled(!m.jobs.contains { $0.state == .done })
                    Divider()
                    pick("تحديد عدة تحميلات", act.many) { act.many.toggle(); act.picked = [] }.disabled(m.jobs.isEmpty)
                    Button("تحديد الكل") { act.many = true; act.picked = Set(shown.map(\.id)) }.disabled(m.jobs.isEmpty)
                    Button("بحث…") { act.query = act.query ?? "" }
                    Divider()
                    Button("محدد السرعة: " + (s.limitKB > 0 ? rate(Int64(s.limitKB) * 1024) : "متوقف")) { act.open(.options(1)) }
                    Button("خيارات…") { act.open(.options(0)) }
                } label: { head("التحميلات") }
                Menu {
                    pick("ترتيب: الأحدث أولاً", act.sort == nil) { act.sort = nil }
                    ForEach(Col.allCases, id: \.self) { k in pick("ترتيب: " + k.label, act.sort == k) { act.sort = k; act.down = false } }
                    Divider()
                    pick("المظهر: فاتح", s.theme == .light) { m.change { $0.theme = .light } }
                    pick("المظهر: داكن", s.theme == .dark) { m.change { $0.theme = .dark } }
                    pick("المظهر: مثل الهاتف", s.theme == .system) { m.change { $0.theme = .system } }
                } label: { head("عرض") }
                Menu {
                    Button("طريقة الاستخدام") { act.open(.help) }
                    Button("فتح مجلد التحميل") { act.folder() }
                    Divider()
                    Button("حول صقر") { act.open(.about) }
                } label: { head("مساعدة") }
            }.padding(.leading, 8).padding(.trailing, 4)
        }.menuOrder(.fixed)
    }
}

private struct Tools: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let picked: [Job]
    private func tool(_ icon: String, _ label: String, _ on: Bool = true, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            VStack(spacing: 3) { Image(icon).resizable().frame(width: 36, height: 36).saturation(on ? 1 : 0); Text(label).font(.tiny).foregroundColor(p.onChrome).lineLimit(1).minimumScaleFactor(0.8) }
                .frame(width: 72).padding(.top, 6).padding(.bottom, 5).opacity(on ? 1 : 0.5).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!on)
    }
    private var gap: some View { (p.tinted ? p.onChrome.opacity(0.3) : p.line).frame(width: 1, height: 56).padding(.horizontal, 3) }
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                tool("t_add", "إضافة رابط") { act.open(.add) }
                tool("t_browser", "المتصفح") { act.go(browser: true) }
                gap
                tool("t_resume", "استئناف", picked.contains(where: \.waiting)) { picked.filter(\.waiting).forEach { m.resume($0.id) } }
                tool("t_stop", "إيقاف", picked.contains(where: \.running)) { picked.forEach { m.pause($0.id) } }
                tool("t_stop_all", "إيقاف الكل", m.jobs.contains(where: \.running)) { m.pauseAll() }
                gap
                tool("t_delete", "حذف", !picked.isEmpty) { act.open(.delete(picked.map(\.id))) }
                tool("t_clear", "حذف المكتملة", m.jobs.contains { $0.state == .done }) { act.open(.clear) }
                gap
                tool("t_options", "خيارات") { act.open(.options(0)) }
                tool("t_queue_start", "استئناف الكل", m.jobs.contains { $0.state == .paused }) { m.resumeAll() }
            }.padding(.horizontal, 4).padding(.vertical, 2)
        }
    }
}

// ---- categories ----

private struct Tree: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let close: (() -> Void)?
    @State private var unfolded: Set<Part> = [.all]
    var body: some View {
        let ink = p.tinted ? p.onChrome : p.ink
        VStack(spacing: 0) {
            HStack { Text("الفئات"); Spacer(); if let close { Button(action: close) { Image(systemName: "xmark").frame(width: 48, height: 44).contentShape(Rectangle()) }.accessibilityLabel("إغلاق الفئات") } }
                .padding(.leading, 12).frame(height: 44).background((p.tinted ? Color.clear : p.ground).ignoresSafeArea(edges: .top))
            (p.tinted ? ink.opacity(0.25) : p.line).frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Part.allCases, id: \.self) { part in
                        node(part, nil, ink)
                        if unfolded.contains(part) { ForEach(Category.allCases, id: \.self) { node(part, $0, ink) } }
                    }
                }.padding(.vertical, 4)
            }
        }.foregroundColor(ink).background((p.tinted ? p.chrome : p.card).ignoresSafeArea())
    }
    private func node(_ part: Part, _ kind: Category?, _ ink: Color) -> some View {
        let on = act.part == part && act.kind == kind, n = m.jobs.filter { part.has($0) && (kind == nil || $0.category == kind) }.count
        return HStack(spacing: 0) {
            if kind == nil {
                Button { if unfolded.contains(part) { unfolded.remove(part) } else { unfolded.insert(part) } } label: {
                    Image(systemName: unfolded.contains(part) ? "minus" : "plus").font(.system(size: 9, weight: .bold)).foregroundColor(p.ink).frame(width: 15, height: 15).background(p.card).border(p.mute).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel((unfolded.contains(part) ? "طي " : "توسيع ") + part.label)
            } else { Spacer().frame(width: 62) }
            Button { act.part = part; act.kind = kind; close?() } label: {
                HStack(spacing: 9) {
                    Image(kind?.art ?? (part == .all ? "t_folder_open" : "t_folder")).resizable().frame(width: 20, height: 20)
                    Text(kind?.label ?? part.label).lineLimit(1); Spacer()
                    if n > 0 { Text("\(n)").font(.note).opacity(0.7) }
                }.padding(.trailing, 12).frame(height: 44).contentShape(Rectangle())
            }.accessibilityAddTraits(on ? .isSelected : [])
        }.buttonStyle(.plain).background(on ? (p.tinted ? ink.opacity(0.24) : p.sel) : .clear)
    }
}

// ---- the table ----

private struct Table: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    let shown: [Job], width: CGFloat
    /// As many columns as fit. The arrow beside a name shows everything else.
    private var cols: [Col] {
        var left = width - 190, l: [Col] = []
        for c in [Col.status, .size, .rate, .left, .date, .desc] where left >= c.width { l.append(c); left -= c.width }
        return Col.allCases.filter(l.contains)
    }
    var body: some View {
        let cols = cols
        VStack(spacing: 0) {
            HStack(spacing: 0) { head(.name).frame(maxWidth: .infinity); ForEach(cols, id: \.self) { c in p.soft.frame(width: 1); head(c).frame(width: c.width - 1) } }.frame(height: 40)
            p.line.frame(height: 1)
            if shown.isEmpty { Text("لا توجد تحميلات في هذه القائمة.").foregroundColor(p.mute).padding(32) }
            ScrollViewReader { r in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { j in
                            VStack(spacing: 0) {
                                Line(j: j, cols: cols)
                                if act.unfolded == j.id { VStack(alignment: .leading, spacing: 8) { Status(j: j, inTable: true) }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(p.ground) }
                                Rule()
                            }.id(j.id)
                        }
                    }.padding(.bottom, 24)
                }.onChange(of: shown.first?.id) { id in if let id, act.unfolded == id { withAnimation { r.scrollTo(id, anchor: .top) } } } // The newest download is on top.
            }
        }
    }
    private func head(_ c: Col) -> some View {
        Button { if act.sort != c { act.sort = c; act.down = false } else if act.down { act.sort = nil; act.down = false } else { act.down = true } } label: {
            HStack(spacing: 3) { Text(c.label).font(.note).lineLimit(1); if act.sort == c { Image(systemName: act.down ? "chevron.down" : "chevron.up").font(.system(size: 9)).foregroundColor(p.mute) }; Spacer(minLength: 0) }.padding(.horizontal, 8).frame(maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("ترتيب")
    }
}

private struct Line: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    let j: Job, cols: [Col]
    private func text(_ c: Col) -> String {
        switch c { case .size: return bytes(j.total); case .status: return j.status; case .left: return j.state == .active ? clockText(j.eta) : ""; case .rate: return j.state == .active ? rate(j.speed) : ""; case .date: return dateText(j.added); default: return j.note }
    }
    private func tap() {
        if act.many { if act.picked.contains(j.id) { act.picked.remove(j.id) } else { act.picked.insert(j.id) } }
        else if !act.picked.contains(j.id) { act.picked = [j.id] }
        else if j.state == .done { act.main(j) } else { act.open(.progress(j.id)) }
    }
    var body: some View {
        let on = act.picked.contains(j.id), open = act.unfolded == j.id
        HStack(spacing: 0) {
            Button(action: tap) {
                HStack(spacing: 8) { Image(j.category.art).resizable().frame(width: 24, height: 24); Text(shownName(j.title)).font(.small).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
                    .padding(.leading, 8).frame(minHeight: 50).contentShape(Rectangle())
            }.accessibilityAddTraits(on ? .isSelected : [])
            Button { withAnimation(.easeOut(duration: 0.18)) { act.unfolded = open ? nil : j.id } } label: {
                Image(systemName: "chevron.down").font(.system(size: 14)).foregroundColor(p.mute).rotationEffect(.degrees(open ? 180 : 0)).frame(width: 40, height: 50).contentShape(Rectangle())
            }.accessibilityLabel(open ? "إخفاء التفاصيل" : "عرض التفاصيل")
            Button(action: tap) {
                HStack(spacing: 0) { ForEach(cols, id: \.self) { c in Text(text(c)).font(.note).foregroundColor(c == .status && j.state == .error ? p.bad : p.ink).lineLimit(c == .status ? 2 : 1).minimumScaleFactor(0.85).padding(.horizontal, 8).frame(width: c.width, alignment: .leading) } }.frame(minHeight: 50).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain).background(on ? p.sel : p.card)
        .contextMenu {
            let all = act.many && on ? m.jobs.filter { act.picked.contains($0.id) } : [j]
            Button("فتح") { act.main(j) }.disabled(j.state != .done)
            Button("فتح المجلد") { act.folder(j) }
            Button("مشاركة الملف") { act.share(j) }.disabled(j.state != .done)
            if j.category == .video || j.category == .image { Button("حفظ في الصور") { act.photos(j) }.disabled(j.state != .done) }
            Divider()
            Button("استئناف التحميل") { all.filter(\.waiting).forEach { m.resume($0.id) } }.disabled(!all.contains(where: \.waiting))
            Button("إيقاف التحميل") { all.forEach { m.pause($0.id) } }.disabled(!all.contains(where: \.running))
            Button("إعادة التحميل من البداية") { act.again(all) }
            Divider()
            Button("تحديد عدة تحميلات") { act.many = true; act.picked.insert(j.id) }
            Button("نسخ الرابط") { UIPasteboard.general.string = all.map(\.url).joined(separator: "\n"); act.say("نُسخ الرابط.") }
            Button("حذف", role: .destructive) { act.open(.delete(all.map(\.id))) }
            Divider()
            Button("خصائص") { act.open(.progress(j.id)) }
        }
    }
}
