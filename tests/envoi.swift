// SPDX-License-Identifier: GPL-2.0-or-later
// Essai de l'envoi dans une vraie vue web, contre tests/faux_garmin.py. Ne contacte jamais Garmin.
import AppKit
let base = CommandLine.arguments[1]
func get(_ p: String) async -> String { String(decoding: try! await URLSession.shared.data(from: URL(string: base + p)!).0, as: UTF8.self) }
@MainActor func run() async {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "ÉCHEC ", what); if !ok { bad += 1 } }
    let t0 = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
    var list = [Measure(date: t0 - 86400, kg: 72)]
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("garmin-\(UUID()).json")
    let g = Garmin(file: f, page: URL(string: base + "/app/import-data")!, patience: 0.2) { list }
    func settle() async { for _ in 0..<150 { try? await Task.sleep(nanoseconds: 100_000_000); if g.state != .sending && g.state != .connecting { return } } }
    func attempt(_ mode: String) async -> String { _ = await get("/mode/" + mode); g.flush(); await settle(); return await get("/got") }

    list.append(Measure(date: t0 + 5, kg: 71.5))
    check(await attempt("ok") == "[]" && g.state == .off, "rien ne part avant la connexion")
    _ = await get("/mode/home"); g.connect(); await settle(); await settle()
    try? await Task.sleep(nanoseconds: 500_000_000); await settle()
    let first = await get("/got")
    check(g.state == .idle && first == "[[[\(Ledger.key(list[1])), 71.5]]]", "connexion, retour à l'import, envoi : \(first)")
    check(g.pending == 0 && g.older == 1, "mesure notée comme envoyée, l'ancienne attend")
    list.append(Measure(date: t0 + 10, kg: 71.4))
    for (mode, what) in [("refused", "refus"), ("error", "erreur 500"), ("changed", "page modifiée"), ("nobutton", "bouton disparu")] {
        _ = await attempt(mode); if case .failed(let why) = g.state { check(g.pending == 1, "\(what), mesure gardée : \(why)") } else { check(false, "\(what) : \(g.state)") }
    }
    _ = await attempt("login"); check(g.state == .login && g.pending == 1, "session expirée, mesure gardée")
    _ = await attempt("dup"); check(g.state == .idle && g.pending == 0, "doublon : déjà chez Garmin")
    _ = await get("/mode/ok"); g.sendHistory(); await settle()
    let old = await get("/got"); check(old == "[[[\(Ledger.key(list[0])), 72.0]]]" && g.older == 0, "envoi des mesures précédentes : \(old)")
    let again = Garmin(file: f, page: URL(string: base + "/app/import-data")!) { list }
    check(again.state == .idle && again.pending == 0, "suivi retrouvé au redémarrage")
    try? FileManager.default.removeItem(at: f)
    print(bad == 0 ? "Tout passe." : "\(bad) échec(s)"); exit(bad == 0 ? 0 : 1)
}
@main struct Main { @MainActor static func main() { let a = NSApplication.shared; a.setActivationPolicy(.accessory); Task { await run() }; a.run() } }
