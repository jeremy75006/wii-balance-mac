// SPDX-License-Identifier: GPL-2.0-or-later
// Envoi vers Garmin Connect par sa propre page d'import, dans une vue web de l'app.
// La connexion se fait sur la page de Garmin : l'app ne lit et ne garde ni l'e-mail ni le mot de passe.
import AppKit
import Combine
import WebKit

@MainActor final class Garmin: NSObject, ObservableObject, NSWindowDelegate, WKUIDelegate {
    enum State: Equatable { case off, connecting, idle, sending, login, failed(String) }
    @Published private(set) var state = State.off
    @Published private(set) var ledger = Ledger()

    private let file: URL, page: URL, patience: Double
    private let measures: () -> [Measure]
    private var web: WKWebView?, window: NSWindow?, busy = false, again = false, retry: Timer?

    /// `patience` : durée de référence des attentes, raccourcie dans les essais.
    init(file: URL, page: URL = URL(string: "https://connect.garmin.com/app/import-data")!, patience: Double = 1, measures: @escaping () -> [Measure]) {
        self.file = file; self.page = page; self.patience = patience; self.measures = measures
        super.init()
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            ledger = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file))
            state = ledger.enabled ? .idle : .off
        } catch { state = .failed("Suivi des envois illisible (\(file.lastPathComponent)). Reconnecte Garmin.") }
        retry = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, case .failed = self.state { self.flush() } }
        }
    }

    var pending: Int { ledger.pending(measures()).count }
    var older: Int { ledger.older(measures()).count }

    private func change(_ edit: (inout Ledger) -> Void) throws {
        var l = ledger; edit(&l)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(l).write(to: file, options: .atomic)
        ledger = l
    }

    // MARK: actions

    func connect() {
        guard !busy else { window?.makeKeyAndOrderFront(nil); return }
        busy = true; state = .connecting
        let v = view(); show()
        v.load(URLRequest(url: page))
        Task {
            var away = 0
            while window?.isVisible == true {
                await pause(1)
                switch await probe() {
                case "ready":
                    busy = false
                    do { try change { if !$0.enabled { $0.enabled = true; $0.since = min($0.since, Date()) } }; state = .idle }
                    catch { state = .failed("Connexion non enregistrée : \(error.localizedDescription)"); return }
                    window?.orderOut(nil); flush(); return
                case "other":                       // connecté, mais arrivé sur une autre page de Garmin Connect
                    away += 1
                    if away % 6 == 0 { v.load(URLRequest(url: page)) }
                default: away = 0
                }
            }
            busy = false; state = ledger.enabled ? .login : .off
        }
    }

    func sendHistory() {
        do { try change { $0.since = .distantPast }; flush() } catch { state = .failed(error.localizedDescription) }
    }

    func disconnect() {
        guard !busy else { return }
        do { try change { $0.enabled = false; $0.since = .distantFuture } } catch { state = .failed(error.localizedDescription); return }
        web?.stopLoading(); web = nil; window?.close(); window = nil; state = .off
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }

    /// Montre la page de Garmin, par exemple si elle demande un accord.
    func show() {
        let v = view()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 760), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.title = "Garmin Connect"; w.contentView = v; w.delegate = self; w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }

    func flush() {
        guard !busy else { again = true; return }
        let list = ledger.pending(measures())
        guard !list.isEmpty else { return }
        busy = true; again = false; state = .sending
        Task {
            let result = await send(list)
            busy = false; state = result
            if again, result == .idle { flush() }
        }
    }

    // MARK: envoi

    private func send(_ list: [Measure]) async -> State {
        let v = view()
        v.load(URLRequest(url: page))
        var login = 0, waited = 0
        search: while true {
            await pause(1); waited += 1
            switch await probe() {
            case "ready": break search
            case "login": login += 1; if login >= 15 { return .login }   // laisse à Garmin le temps de rouvrir la session seul
            default: login = 0
            }
            if waited >= 45 { return .failed("La page d'import de Garmin ne répond pas") }
        }
        let name = "balance-\(Ledger.key(list.last!)).fit"
        var text: String?
        do {
            text = try await v.callAsyncJavaScript(Self.upload, arguments: ["data": Fit.weights(list).base64EncodedString(), "name": name, "unit": patience * 1000], contentWorld: .page) as? String
        } catch { return .failed("L'envoi a été interrompu") }
        guard let text, let r = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return .failed("Réponse de Garmin illisible") }
        guard let status = r["status"] as? Int else { return .failed(r["error"] as? String ?? "Garmin n'a pas répondu") }
        if status == 401 || status == 403 { return .login }
        switch Reply(status: status, body: r["body"] as? String ?? "") {
        case .refused(let why): return .failed(why)
        case .accepted:
            do { try change { $0.sent.formUnion(list.map(Ledger.key)) }; return .idle }
            catch { return .failed("Envoyé, mais le suivi n'a pas pu être enregistré : \(error.localizedDescription)") }
        }
    }

    private func pause(_ n: Double) async { try? await Task.sleep(nanoseconds: UInt64(n * patience * 1e9)) }

    private func probe() async -> String {
        guard let u = web?.url, u.host == page.host, u.scheme == page.scheme else { return "login" }
        if u.path.contains("signin") || u.path.contains("login") { return "login" }
        guard u.path.contains("import-data") else { return "other" }
        let found = try? await web?.callAsyncJavaScript("return !!document.querySelector('input[type=file]')", arguments: [:], contentWorld: .page) as? Bool
        return found == true ? "ready" : "wait"
    }

    private func view() -> WKWebView {
        if let web { return web }
        let c = WKWebViewConfiguration()
        c.userContentController.addUserScript(WKUserScript(source: Self.listen, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 760), configuration: c)
        v.uiDelegate = self; web = v
        return v
    }

    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        v.load(a.request); return nil
    }

    /// Note la réponse du service d'import, et rien d'autre. Actif uniquement sur la page d'import.
    private static let listen = """
    (() => {
      const mine = (m, u) => location.pathname.includes('import-data') && String(m).toUpperCase() === 'POST' && /\\/upload(\\/|$|\\?|\\.)/.test(String(u));
      const f = window.fetch;
      window.fetch = async function (i, o) {
        const r = await f.apply(this, arguments);
        try { if (mine((o && o.method) || (i && i.method) || 'GET', (i && i.url) || i)) { const body = await r.clone().text(); window.__balance = { status: r.status, body }; } } catch (e) {}
        return r;
      };
      const open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (m, u) {
        if (mine(m, u)) this.addEventListener('load', () => { let body = ''; try { body = typeof this.response === 'string' ? this.response : JSON.stringify(this.response); } catch (e) {} window.__balance = { status: this.status, body }; });
        return open.apply(this, arguments);
      };
    })();
    """

    /// Dépose le fichier dans la page, presse son bouton d'import, attend la réponse.
    private static let upload = """
    const wait = n => new Promise(r => setTimeout(r, n * unit));
    const usable = () => [...document.querySelectorAll('button, input[type=submit]')].filter(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true' && b.getClientRects().length);
    const label = b => (b.innerText || b.value || '').trim();
    const before = new Set(usable());
    window.__balance = null;
    const input = document.querySelector('input[type=file]');
    if (!input) return JSON.stringify({ error: "La page d'import de Garmin a changé" });
    const bytes = Uint8Array.from(atob(data), c => c.charCodeAt(0));
    const box = new DataTransfer();
    box.items.add(new File([bytes], name, { type: 'application/octet-stream' }));
    input.files = box.files;
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new Event('change', { bubbles: true }));
    let pressed = false;
    for (let i = 0; i < 20 && !pressed && !window.__balance; i++) {
      await wait(0.5);
      const all = usable().filter(b => /^import/i.test(label(b)) || /importieren$/i.test(label(b)) || b.id === 'import-data-start');
      const b = all.find(b => !before.has(b)) || (i > 5 ? all[0] : null);
      if (b) { b.click(); pressed = true; }
    }
    if (!pressed && !window.__balance) return JSON.stringify({ error: "Bouton d'import introuvable sur la page de Garmin" });
    for (let i = 0; i < 60 && !window.__balance; i++) await wait(0.5);
    return JSON.stringify(window.__balance || { error: "Garmin n'a pas confirmé la réception" });
    """
}
