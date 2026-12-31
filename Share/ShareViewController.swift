import UIKit
import UniformTypeIdentifiers

/// "Share" in YouTube or Instagram, then Saqr: passes the link on to the app and gets out of the way.
final class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { @MainActor in
            let text = await find()
            if text.isEmpty { return note("لا يوجد رابط في ما شاركته.") }
            var c = URLComponents(); c.scheme = "saqr"; c.host = "add"; c.queryItems = [URLQueryItem(name: "text", value: text)]
            if let u = c.url, open(u) { end() } else { UIPasteboard.general.string = text; note("نُسخ الرابط. افتح صقر واضغط «إضافة رابط» ثم «لصق».") }
        }
    }
    private func find() async -> String {
        let all = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        for t in [UTType.url, .plainText] {
            for a in all where a.hasItemConformingToTypeIdentifier(t.identifier) {
                let v = try? await a.loadItem(forTypeIdentifier: t.identifier)
                if let u = v as? URL, !u.isFileURL { return u.absoluteString }
                if let s = v as? String, s.contains("http") { return s }
            }
        }
        return ""
    }
    private func open(_ u: URL) -> Bool {
        var r: UIResponder? = self
        while let n = r { if let a = n as? UIApplication { a.open(u, options: [:], completionHandler: nil); return true }; r = n.next }
        return false
    }
    private func end() { extensionContext?.completeRequest(returningItems: nil) }
    private func note(_ t: String) {
        let a = UIAlertController(title: "صقر", message: t, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "حسناً", style: .default) { _ in self.end() }); present(a, animated: true)
    }
}
