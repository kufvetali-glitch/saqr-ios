import SwiftUI

/// A small window: title bar with the app's icon and a close button, then the contents on a plain face, buttons at the end.
struct Win<Content: View, Foot: View>: View {
    @Environment(\.pal) private var p
    let title: String, close: () -> Void
    @ViewBuilder var foot: Foot
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image("logo").resizable().frame(width: 22, height: 22)
                Text(title).font(.base).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).frame(width: 48, height: 46).contentShape(Rectangle()) }.accessibilityLabel("إغلاق النافذة")
            }.padding(.leading, 12).frame(height: 46).background(p.card)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(GeometryReader { g in Color.clear.preference(key: Tall.self, value: g.size.height) })
            }
            .onPreferenceChange(Tall.self) { height = $0 }
            .frame(maxHeight: height) // As tall as its contents, and scrolls when the screen has less.
            Flow(spacing: 8, end: true) { foot }.padding(.horizontal, 14).padding(.bottom, 14)
        }
        .foregroundColor(p.ink).font(.base).background(p.ground).clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(p.btnLine))
        .frame(maxWidth: 560).padding(.horizontal, 12).padding(.vertical, 12)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }
}
private struct Tall: PreferenceKey { static let defaultValue: CGFloat = 0; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) } }

/// Buttons in a row that wraps.
struct Flow: Layout {
    var spacing: CGFloat = 8, end = false
    private func rows(_ w: CGFloat, _ s: Subviews) -> [[(Int, CGSize)]] {
        var out: [[(Int, CGSize)]] = [[]], x: CGFloat = 0
        for i in s.indices {
            let z = s[i].sizeThatFits(.unspecified)
            if x > 0 && x + z.width > w { out.append([]); x = 0 }
            out[out.count - 1].append((i, z)); x += z.width + spacing
        }
        return out.filter { !$0.isEmpty }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 320, r = rows(w, subviews)
        return CGSize(width: w, height: r.map { $0.map(\.1.height).max() ?? 0 }.reduce(0, +) + spacing * CGFloat(max(0, r.count - 1)))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = b.minY
        for r in rows(b.width, subviews) {
            var x = end ? b.maxX - r.map(\.1.width).reduce(0, +) - spacing * CGFloat(r.count - 1) : b.minX
            for (i, z) in r { subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z)); x += z.width + spacing }
            y += (r.map(\.1.height).max() ?? 0) + spacing
        }
    }
}

struct Btn: View {
    @Environment(\.pal) private var p
    @Environment(\.isEnabled) private var on
    let label: String; var main = false, wide = false; let f: () -> Void
    init(_ label: String, main: Bool = false, wide: Bool = false, _ f: @escaping () -> Void) { self.label = label; self.main = main; self.wide = wide; self.f = f }
    var body: some View {
        Button(action: f) { Text(label).font(.base).foregroundColor(p.ink).padding(.horizontal, 12).frame(minWidth: 84, maxWidth: wide ? .infinity : nil, minHeight: 44) }
            .buttonStyle(Face(main: main)).opacity(on ? 1 : 0.45)
    }
    private struct Face: ButtonStyle {
        @Environment(\.pal) private var p; let main: Bool
        func makeBody(configuration c: Configuration) -> some View {
            c.label.background(c.isPressed ? p.sel : p.btn).clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(main || c.isPressed ? p.accent : p.btnLine, lineWidth: main ? 2 : 1)).contentShape(Rectangle())
        }
    }
}

/// A sunken text box.
struct Field: View {
    @Environment(\.pal) private var p
    @FocusState private var on: Bool
    @Binding var text: String
    var hint = "", latin = false, lines = 1, label = "", go: () -> Void = {}
    var body: some View {
        Group {
            if lines == 1 { TextField("", text: $text).submitLabel(latin ? .go : .done).onSubmit(go) }
            else { TextField("", text: $text, axis: .vertical).lineLimit(lines...(lines + 2)) }
        }
        .focused($on).font(.base).foregroundColor(p.ink).tint(p.accent)
        .keyboardType(latin ? .URL : .default).textInputAutocapitalization(latin ? .never : nil).autocorrectionDisabled(latin)
        .multilineTextAlignment(latin && !text.isEmpty ? .trailing : .leading)
        .background(alignment: .topLeading) { if text.isEmpty { Text(hint).font(.base).foregroundColor(p.mute).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) } }
        .padding(.horizontal, 10).padding(.vertical, 9).frame(minHeight: 44).background(p.card)
        .clipShape(RoundedRectangle(cornerRadius: 3)).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(on ? p.accent : p.btnLine, lineWidth: on ? 2 : 1))
        .contentShape(Rectangle()).onTapGesture { on = true }
        .accessibilityLabel(label.isEmpty ? hint : label)
    }
}

struct Check: View {
    @Environment(\.pal) private var p
    let label: String; var hint: String?; let on: Bool; let set: (Bool) -> Void
    init(_ label: String, _ on: Bool, hint: String? = nil, _ set: @escaping (Bool) -> Void) { self.label = label; self.on = on; self.hint = hint; self.set = set }
    var body: some View {
        Button { set(!on) } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3).fill(on ? p.accent : p.card).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(on ? p.accent : p.btnLine))
                    .overlay { if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(p.onAccent) } }.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 0) { Text(label).font(.base).foregroundColor(p.ink); if let hint { Text(hint).font(.note).foregroundColor(p.mute) } }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A label with a drop-down list beside it.
struct Combo<T: Hashable>: View {
    @Environment(\.pal) private var p
    let label: String, options: [(T, String)], value: T; var hint: String?; let set: (T) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text(label).frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    ForEach(options.indices, id: \.self) { i in Button { set(options[i].0) } label: { if options[i].0 == value { Label(options[i].1, systemImage: "checkmark") } else { Text(options[i].1) } } }
                } label: {
                    HStack { Text(options.first { $0.0 == value }?.1 ?? "\(value)").lineLimit(1); Spacer(minLength: 4); Image(systemName: "chevron.down").font(.system(size: 12)).foregroundColor(p.mute) }
                        .font(.base).foregroundColor(p.ink).padding(.horizontal, 10).frame(width: 158).frame(minHeight: 44).background(p.card).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(p.btnLine)).contentShape(Rectangle())
                }.accessibilityLabel(label)
            }
            if let hint { Text(hint).font(.note).foregroundColor(p.mute) }
        }
    }
}

struct Rule: View { @Environment(\.pal) private var p; var body: some View { p.soft.frame(height: 1) } }

/// Tabs over a white page, joined to it.
struct Tabbed<Content: View>: View {
    @Environment(\.pal) private var p
    let names: [String]; @Binding var at: Int; @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(names.indices, id: \.self) { i in
                        Button { at = i } label: {
                            Text(names[i]).font(.base).foregroundColor(i == at ? p.ink : p.mute).padding(.horizontal, 12).frame(height: 44).background(i == at ? p.card : p.ground).border(p.line)
                                .overlay(alignment: .top) { if i == at { p.accent.frame(height: 2) } }
                        }.buttonStyle(.plain).accessibilityAddTraits(i == at ? .isSelected : [])
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(p.card).border(p.line)
        }
    }
}

/// One line of facts: what it is, then its value.
struct Fact: View {
    @Environment(\.pal) private var p
    let label: String, value: String; var color: Color?
    init(_ label: String, _ value: String, _ color: Color? = nil) { self.label = label; self.value = value; self.color = color }
    var body: some View {
        if !value.isEmpty {
            HStack(alignment: .top, spacing: 0) { Text(label).foregroundColor(p.mute).frame(width: 104, alignment: .leading); Text(value).foregroundColor(color ?? p.ink).frame(maxWidth: .infinity, alignment: .leading) }
                .font(.small).accessibilityElement(children: .combine)
        }
    }
}

struct Bar: View {
    @Environment(\.pal) private var p; let fraction: Double
    var body: some View {
        GeometryReader { g in Rectangle().fill(Palette.fill).frame(width: max(0, g.size.width - 2) * min(1, max(0, fraction))).padding(1) }
            .frame(height: 20).background(p.off).border(p.btnLine).accessibilityElement().accessibilityLabel("التقدم").accessibilityValue("\(Int(fraction * 100))%")
    }
}
/// Which parts of the file have arrived. Drawn from the right, the way Arabic reads.
struct Segments: View {
    @Environment(\.pal) private var p; let pieces: [Float]
    var body: some View {
        Canvas { c, s in
            let w = s.width / CGFloat(pieces.count)
            for (i, f) in pieces.enumerated() where f > 0 { let x = w * CGFloat(f); c.fill(Path(CGRect(x: s.width - CGFloat(i) * w - x, y: 1, width: x + 0.5, height: s.height - 2)), with: .color(p.seg)) }
        }.environment(\.layoutDirection, .leftToRight).frame(height: 20).background(p.off).border(p.btnLine).accessibilityHidden(true)
    }
}
struct Spark: View {
    @Environment(\.pal) private var p; let v: [Int64]
    var body: some View {
        Canvas { c, s in
            let top = Double(max(1, v.max() ?? 1)); var line = Path(), area = Path(); area.move(to: CGPoint(x: 0, y: s.height))
            for (i, y) in v.enumerated() { let q = CGPoint(x: CGFloat(i) * s.width / CGFloat(max(1, v.count - 1)), y: s.height - Double(y) / top * s.height * 0.92); if i == 0 { line.move(to: q) } else { line.addLine(to: q) }; area.addLine(to: q) }
            area.addLine(to: CGPoint(x: s.width, y: s.height)); area.closeSubpath()
            c.fill(area, with: .color(p.off.opacity(0.6))); c.stroke(line, with: .color(p.ink), lineWidth: 1.6)
        }.environment(\.layoutDirection, .leftToRight).frame(height: 44).accessibilityHidden(true)
    }
}

/// Progress as a moon that fills from the right until it is the full moon of the app's icon.
struct Moon: View {
    let fraction: Double
    var body: some View {
        Canvas { c, s in
            let r = min(s.width, s.height) / 2, m = CGPoint(x: s.width / 2, y: s.height / 2), box = CGRect(x: m.x - r, y: m.y - r, width: 2 * r, height: 2 * r), img = c.resolve(Image("moon"))
            c.fill(Path(ellipseIn: box.insetBy(dx: 1, dy: 1)), with: .color(Color(0x1B2833)))
            c.drawLayer { l in l.opacity = 0.2; l.draw(img, in: box) }
            // The lit area is exactly the finished share: half a disc, less or plus half an ellipse.
            let a = r * (1 - 2 * fraction); var lit = Path()
            for i in 0...40 { let t = -Double.pi / 2 + Double.pi * Double(i) / 40, q = CGPoint(x: m.x + r * cos(t), y: m.y + r * sin(t)); if i == 0 { lit.move(to: q) } else { lit.addLine(to: q) } }
            for i in 0...40 { let t = Double.pi / 2 - Double.pi * Double(i) / 40; lit.addLine(to: CGPoint(x: m.x + a * cos(t), y: m.y + r * sin(t))) }
            lit.closeSubpath()
            c.drawLayer { l in l.clip(to: lit); l.draw(img, in: box) }
        }.environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
    }
}
