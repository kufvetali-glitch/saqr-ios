import SwiftUI
import WebKit

private let chromes = [("أخضر غامق", 0x0F3D2E), ("كحلي", 0x1D3557), ("عنابي", 0x5A1E2E), ("بنفسجي", 0x3B2A5E), ("فحمي", 0x2B2F33)]

struct OptionsWin: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @EnvironmentObject var m: Manager
    @State var tab: Int
    @State private var version = ""
    @State private var busy = false

    var body: some View {
        let s = m.settings
        Win(title: "خيارات صقر", close: act.close) { Btn("موافق", main: true, act.close) } content: {
            Tabbed(names: ["عام", "الاتصال", "المظهر", "الصيانة"], at: $tab) {
                switch tab {
                case 0:
                    Combo(label: "الجودة المعتادة", options: usualQualities.map { ($0, Formats.name($0)) }, value: s.quality, hint: "تُختار لك مسبقاً عند كل فيديو") { v in m.change { $0.quality = v } }
                    Check("مجلد لكل فئة", s.sortFolders, hint: "داخل مجلد «صقر» في تطبيق الملفات") { v in m.change { $0.sortFolders = v } }
                    DoneOptions()
                case 1:
                    Combo(label: "أقصى عدد للاتصالات", options: [1, 4, 8, 16, 32].map { ($0, "\($0)") }, value: s.connections, hint: "لكل ملف. 16 مناسب لأغلب المواقع") { v in m.change { $0.connections = v } }
                    Combo(label: "تحميلات في الوقت نفسه", options: [1, 2, 3, 4, 5, 8].map { ($0, "\($0)") }, value: s.maxActive, hint: "البقية تنتظر دورها") { v in m.change { $0.maxActive = v } }
                    LimitOptions()
                    Check("متابعة التحميل خارج التطبيق", s.background, hint: "يبقى صقر يعمل حتى تنتهي التحميلات، ويستهلك بطارية أكثر") { v in m.change { $0.background = v } }
                    Check("التحميل بالواي فاي فقط", s.wifiOnly, hint: "يوفّر رصيد الإنترنت في شريحتك") { v in m.change { $0.wifiOnly = v } }
                case 2:
                    Text("لون القائمة والشريط")
                    Flow(spacing: 1) {
                        dot("عادي", s.chrome == 0, AnyShapeStyle(LinearGradient(colors: [Color(0xFDFDFD), Color(0xCBD6E2)], startPoint: .top, endPoint: .bottom)), .black) { m.change { $0.chrome = 0 } }
                        ForEach(chromes, id: \.1) { n, c in dot(n, s.chrome == c, AnyShapeStyle(Color(c)), Color.on(c)) { m.change { $0.chrome = c } } }
                        ColorPicker("لون مخصص", selection: Binding(get: { Color(s.chrome == 0 ? 0x1D5FA8 : s.chrome) }, set: { c in m.change { $0.chrome = rgb(c) } }), supportsOpacity: false).labelsHidden().frame(width: 44, height: 44)
                    }
                    Combo(label: "السمة", options: [(ThemeMode.light, "فاتحة"), (.dark, "داكنة"), (.system, "مثل الهاتف")], value: s.theme) { v in m.change { $0.theme = v } }
                default:
                    Text("محرك الفيديو " + ltr(version)); Text("حدّثه إن توقف موقع عن العمل.").font(.note).foregroundColor(p.mute)
                    Btn(busy ? "يحدّث…" : "تحديث المحرك") {
                        busy = true
                        Task {
                            do { let new = try await m.engine.update(force: true); act.say(new ? "حُدّث محرك الفيديو." : "لديك أحدث إصدار.") } catch { act.say("تعذّر التحديث. تحقق من الإنترنت.") }
                            version = await m.engine.version(); busy = false
                        }
                    }.disabled(busy)
                    Rule(); Text("الحسابات"); Text("يمسح الحسابات المفتوحة في متصفح صقر.").font(.note).foregroundColor(p.mute)
                    Btn("تسجيل الخروج من كل المواقع") { WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { act.say("سُجّل الخروج من كل المواقع.") } }
                }
            }
        }.task { version = await m.engine.version() }
    }

    private func rgb(_ c: Color) -> Int {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        func n(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return max(1, n(r) << 16 | n(g) << 8 | n(b)) // 0 means the plain bars.
    }
    private func dot(_ name: String, _ on: Bool, _ fill: AnyShapeStyle, _ tick: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Circle().fill(fill).overlay(Circle().strokeBorder(p.btnLine)).overlay { if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundColor(tick) } }
                .padding(5).overlay(Circle().strokeBorder(on ? p.ink : .clear, lineWidth: 2)).frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
