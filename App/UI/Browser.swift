import SwiftUI
import WebKit

private let sites = [("يوتيوب", "https://m.youtube.com/"), ("إنستقرام", "https://www.instagram.com/"), ("تيك توك", "https://www.tiktok.com/"), ("فيسبوك", "https://m.facebook.com/"),
    ("إكس", "https://x.com/"), ("سناب شات", "https://www.snapchat.com/spotlight"), ("Pinterest", "https://www.pinterest.com/"), ("جوجل", "https://www.google.com/")]

/// Holds the page, so it survives while the list is open.
@MainActor final class Web: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var url = ""
    @Published var progress = 1.0
    @Published var loading = false
    @Published var failed: String?
    let view: WKWebView
    weak var act: Act?
    private var watch: [NSKeyValueObservation] = []

    override init() {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true; c.mediaTypesRequiringUserActionForPlayback = .all
        c.applicationNameForUserAgent = "Version/18.7 Mobile/15E148 Safari/604.1" // Some sites refuse to sign in a browser they do not know.
        view = WKWebView(frame: .zero, configuration: c)
        super.init()
        view.navigationDelegate = self; view.uiDelegate = self; view.allowsBackForwardNavigationGestures = true
        watch = [
            view.observe(\.url) { [weak self] v, _ in Task { @MainActor in if let u = v.url?.absoluteString, u != "about:blank" { self?.url = u } } },
            view.observe(\.estimatedProgress) { [weak self] v, _ in Task { @MainActor in self?.progress = v.estimatedProgress } },
            view.observe(\.isLoading) { [weak self] v, _ in Task { @MainActor in self?.loading = v.isLoading } },
        ]
    }
    func open(_ t: String) {
        var q = CharacterSet.alphanumerics; q.insert(charactersIn: "-._~")
        let a = Links.address(t) ?? "https://www.google.com/search?q=" + (t.trimmed.addingPercentEncoding(withAllowedCharacters: q) ?? "")
        if let u = Links.make(a) { failed = nil; url = u.absoluteString; view.load(URLRequest(url: u)) }
    }
    func home() { view.stopLoading(); view.loadHTMLString("", baseURL: nil); url = ""; failed = nil }

    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Links that ask for another app stay here.
        decisionHandler(["http", "https", "about", "blob", "data"].contains(a.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel)
    }
    func webView(_ v: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let h = r.response as? HTTPURLResponse, d = h?.value(forHTTPHeaderField: "Content-Disposition")
        guard r.isForMainFrame, let u = r.response.url, Links.isValid(u.absoluteString), !r.canShowMIMEType || d?.lowercased().hasPrefix("attachment") == true else { return decisionHandler(.allow) }
        decisionHandler(.cancel)
        let page = v.url?.absoluteString ?? ""
        Task {
            let host = u.host ?? "", l = await v.configuration.websiteDataStore.httpCookieStore.allCookies().filter { let c = $0.domain.trimmingCharacters(in: ["."]); return host == c || host.hasSuffix("." + c) }
            let name = Links.nameFromDisposition(d) ?? r.response.suggestedFilename
            act?.open(.file(.init(url: u.absoluteString, name: name, ua: Manager.safari, referrer: page, cookie: l.isEmpty ? nil : l.map { "\($0.name)=\($0.value)" }.joined(separator: "; "))))
        }
    }
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { v.load(a.request); return nil }
    func webView(_ v: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { failed = nil }
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let c = (e as NSError).code
        if c != NSURLErrorCancelled && c != 102 { failed = "تعذّر فتح الصفحة. تحقق من العنوان والإنترنت." } // 102: the page became a download.
    }
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) { v.reload() }
    func webView(_ v: WKWebView, contextMenuConfigurationForElement e: WKContextMenuElementInfo, completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let u = e.linkURL?.absoluteString, Links.isValid(u) else { return completionHandler(nil) }
        completionHandler(UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: "تحميل هذا الرابط", image: UIImage(systemName: "arrow.down.circle")) { _ in self?.act?.add(u) },
                UIAction(title: "فتح", image: UIImage(systemName: "safari")) { _ in self?.open(u) },
                UIAction(title: "نسخ الرابط", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = u },
            ])
        })
    }
}

private struct Page: UIViewRepresentable {
    let web: Web
    func makeUIView(context: Context) -> WKWebView { web.view }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

/// A small browser with a download button. Signing in here lets Saqr reach what the account can see.
struct BrowserScreen: View {
    @Environment(\.pal) private var p
    @EnvironmentObject var act: Act
    @StateObject private var web = Web()
    @State private var typed = ""
    @FocusState private var typing: Bool

    private func icon(_ n: String, _ label: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: n).font(.system(size: 17)).frame(width: 40, height: 44).contentShape(Rectangle()) }.foregroundColor(p.onChrome).accessibilityLabel(label) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                icon("list.bullet", "رجوع إلى التحميلات") { act.go(browser: false) }
                icon("house", "الصفحة الأولى") { web.home() }
                icon("chevron.backward", "الصفحة السابقة") { if web.view.canGoBack { web.view.goBack() } else { web.home() } }.disabled(web.url.isEmpty).opacity(web.url.isEmpty ? 0.4 : 1)
                TextField("", text: $typed, prompt: Text("ابحث أو اكتب عنواناً").foregroundColor(p.mute)).focused($typing).font(.base).foregroundColor(p.ink).keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                    .onSubmit { if !typed.trimmed.isEmpty { web.open(typed) } }.multilineTextAlignment(typed.isEmpty ? .leading : .trailing)
                    .padding(.horizontal, 10).frame(height: 42).background(p.card).clipShape(RoundedRectangle(cornerRadius: 3)).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(typing ? p.accent : p.btnLine)).accessibilityLabel("العنوان")
                icon(web.loading ? "xmark" : "arrow.clockwise", web.loading ? "إيقاف" : "إعادة تحميل الصفحة") { if web.loading { web.view.stopLoading() } else { web.view.reload() } }.disabled(web.url.isEmpty).opacity(web.url.isEmpty ? 0.4 : 1)
            }.padding(.horizontal, 4).padding(.vertical, 6).background(p.bar.ignoresSafeArea(edges: .top))
            p.line.frame(height: 1)
            ZStack(alignment: .bottom) {
                Page(web: web)
                if web.url.isEmpty { start }
                if let f = web.failed { VStack(spacing: 12) { Text(f).multilineTextAlignment(.center); Btn("إعادة المحاولة", main: true) { web.open(web.url) } }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).background(p.ground) }
                if web.loading && !web.url.isEmpty { VStack { ProgressView(value: min(1, web.progress)).tint(p.accent); Spacer() } }
                // The panel that a download manager lays over a video.
                if Links.isVideoPage(web.url) {
                    Button { act.open(.video(web.url)) } label: {
                        HStack(spacing: 10) { Image("t_resume").resizable().frame(width: 28, height: 28); Text("تحميل هذا الفيديو").font(.base).foregroundColor(p.ink) }
                            .padding(.horizontal, 14).frame(height: 50).background(p.btn).clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.accent, lineWidth: 2))
                    }.buttonStyle(.plain).padding(.bottom, 20)
                }
            }
        }
        .background(p.ground.ignoresSafeArea()).foregroundColor(p.ink)
        .onAppear { web.act = act; take() }.onChange(of: act.visit) { _ in take() }
        .onChange(of: web.url) { if !typing { typed = $0 } }
        .onChange(of: typing) { on in if on { DispatchQueue.main.async { UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil) } } else if typed.isEmpty { typed = web.url } }
    }
    private func take() { if let v = act.visit { act.visit = nil; web.open(v) } }

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("افتح موقعاً").font(.large)
                Text("افتح الفيديو الذي تريده، وسيظهر أسفل الشاشة زر «تحميل هذا الفيديو». إن طلب الموقع حساباً فسجّل الدخول هنا.").foregroundColor(p.mute).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(sites, id: \.1) { n, u in
                        Button { web.open(u) } label: { Text(n).font(.head).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 56).background(p.btn).clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.btnLine)) }.buttonStyle(.plain)
                    }
                }
            }.padding(20)
        }.background(p.ground)
    }
}
