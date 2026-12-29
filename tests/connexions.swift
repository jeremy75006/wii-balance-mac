// SPDX-License-Identifier: GPL-2.0-or-later
// Essai des connexions par clé et par autorisation, contre tests/faux_services.py. Aucun vrai service, trousseau intact.
import AppKit
let base = CommandLine.arguments[1]
func get(_ p: String) async -> String { String(decoding: try! await URLSession.shared.data(from: URL(string: base + p)!).0, as: UTF8.self) }
func local(_ u: URL) -> URL { let s = u.absoluteString.replacingOccurrences(of: "https://", with: base + "/"); precondition(s.hasPrefix(base)); return URL(string: s)! }
@MainActor func run() async {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "ÉCHEC ", what); if !ok { bad += 1 } }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("services-\(UUID())")
    var safe: [Service: Credential] = [:], opened = 0
    let vault = Vault(load: { safe[$0] }, save: { safe[$0] = $1; return true })
    var list: [Measure] = []
    func make(_ s: Service, browser: Bool = true) -> Cloud {
        Cloud(s, file: dir.appendingPathComponent("\(s.rawValue).json"), vault: vault,
              browse: { u in opened += 1; if browser { Task { _ = try? await URLSession.shared.data(from: local(u)) } } },
              reroute: { var r = $0; r.url = local(r.url!); return r }) { list }
    }
    func settle(_ c: Cloud) async { for _ in 0..<200 { try? await Task.sleep(nanoseconds: 50_000_000); if c.state != .sending && c.state != .connecting { return } } }
    func failed(_ c: Cloud) -> String? { if case .failed(let w) = c.state { w } else { nil } }

    for s in Service.allCases where s.access == .key || s.access == .oauth {
        let t0 = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded() + 60)
        let n = s.name, key = s.access == .key, good = Credential(key: "good", client: "id", secret: "s&=")
        list = [Measure(date: t0 - 90000, kg: 72), Measure(date: t0 - 86400 * 3, kg: 73)].sorted { $0.date < $1.date }
        _ = await get("/mode/ok")
        let c = make(s)
        c.flush(); check(c.state == .off, "\(n) : rien ne part avant la connexion")
        c.connect(Credential(key: "bad", client: "id", secret: "bad")); await settle(c)
        check(failed(c) != nil && !c.ledger.enabled && safe[s] == nil, "\(n) : mauvaise clé refusée et non gardée : \(failed(c) ?? "")")
        if !key {
            _ = await get("/mode/denied"); c.connect(good); await settle(c)
            check(failed(c) != nil && safe[s] == nil, "\(n) : autorisation refusée : \(failed(c) ?? "")")
            if s == .strava { _ = await get("/mode/unticked"); c.connect(good); await settle(c); check(failed(c) != nil, "\(n) : case décochée : \(failed(c) ?? "")") }
            let quiet = make(s, browser: false)
            quiet.connect(good); try? await Task.sleep(nanoseconds: 300_000_000); quiet.cancel(); try? await Task.sleep(nanoseconds: 300_000_000)
            check(quiet.state == .off && safe[s] == nil, "\(n) : attente annulée")
        }
        _ = await get("/mode/ok"); c.connect(good); await settle(c)
        check(c.state == .idle && safe[s] != nil, "\(n) : connecté")
        let none = await get("/got"); check(none == "[]", "\(n) : les anciennes mesures attendent")
        list.append(Measure(date: t0 + 5, kg: 71.5)); c.flush(); await settle(c)
        let one = await get("/got"); check(c.state == .idle && c.pending == 0 && one.contains("71") && one.contains("renew R1") == !key, "\(n) : envoi \(one)")
        list.append(Measure(date: t0 + 10, kg: 71.4))
        for m in ["500", "403"] { _ = await get("/mode/" + m); c.flush(); await settle(c); check(failed(c) != nil && c.pending == 1, "\(n) : erreur \(m), mesure gardée : \(failed(c) ?? "")") }
        _ = await get("/mode/401"); c.flush(); await settle(c); check(c.state == .login && c.pending == 1, "\(n) : accès retiré, mesure gardée")
        _ = await get("/mode/ok"); let before = opened
        if key { c.connect(good) } else { c.connect(nil) }
        await settle(c); try? await Task.sleep(nanoseconds: 100_000_000); await settle(c)
        check(c.state == .idle && c.pending == 0 && (opened == before + 1) == !key, "\(n) : reconnexion, la mesure en attente part")
        if !key {
            list.append(Measure(date: t0 + 15, kg: 71.3)); safe[s]!.expires = .distantPast; _ = await get("/mode/revoked")
            let later = make(s); later.flush(); await settle(later); check(later.state == .login && later.pending == 1, "\(n) : après redémarrage, renouvellement refusé")
            _ = await get("/mode/ok"); later.flush(); await settle(later); check(later.state == .idle && later.pending == 0, "\(n) : renouvellement accepté")
        }
        let last = make(s)
        if s.currentOnly { check(last.older == 0, "\(n) : pas d'historique proposé") } else {
            check(last.older == 2, "\(n) : deux mesures précédentes proposées")
            _ = await get("/mode/second"); last.sendHistory(); await settle(last)
            if s != .intervals { check(failed(last) != nil && last.pending == 1, "\(n) : panne au milieu, une seule reste à envoyer"); _ = await get("/mode/ok"); last.flush(); await settle(last) }
            check(last.state == .idle && last.pending == 0, "\(n) : historique envoyé")
        }
        last.disconnect(); check(last.state == .off && safe[s] == nil, "\(n) : déconnexion, accès effacé")
    }
    try? FileManager.default.removeItem(at: dir)
    print(bad == 0 ? "Tout passe." : "\(bad) échec(s)"); exit(bad == 0 ? 0 : 1)
}
@main struct Main { @MainActor static func main() { let a = NSApplication.shared; a.setActivationPolicy(.accessory); Task { await run() }; a.run() } }
