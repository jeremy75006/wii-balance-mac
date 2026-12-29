// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "ÉCHEC ", what); if !ok { failures += 1 } }
func hex(_ s: String) -> [UInt8] { let h = s.filter(\.isHexDigit).map { UInt8($0.hexDigitValue!) }; return stride(from: 0, to: h.count, by: 2).map { h[$0] << 4 | h[$0 + 1] } }

// Calibrages de vraies planches publiés sur WiiBrew.
let boards = [("US", "01690000 07BC118B06BA4652 0E6E18790D5D4D4C 152E1F7114075451 A906B4F0", "1901"),
              ("Japon 1", "41690000 49690c670aa44ab6 507c133d116d51a6 57871a17183f589e d894ce81", "1b01"),
              ("Japon 2", "01690000 136613f20bf64891 1a5f1aa312dd4f48 215a216219ce560f b934f528", "1101"),
              ("Finlande", "55690000 4DA9427B4C233658 5436496D53093D1C 5AC9506659FC43EF 7955CB1A", "1801")]
for (n, b, t) in boards { check(Calibration(block: hex(b), tail: hex(t)) != nil, "somme de contrôle, planche \(n)") }
var bad = hex(boards[0].1); bad[10] ^= 1
check(Calibration(block: bad, tail: hex("1901")) == nil, "calibrage abîmé refusé")

let c = Calibration(block: hex(boards[0].1), tail: hex("1901"))!
func report(_ raw: [Double], temp: UInt8 = 0x19, battery: UInt8 = 0x83, button: UInt8 = 0) -> [UInt8] {
    [0x34, 0, button] + raw.flatMap { [UInt8(Int($0) >> 8), UInt8(Int($0) & 255)] } + [temp, 0, battery] + Array(repeating: 0, count: 8)
}
let near = { (a: Double, b: Double, e: Double) in abs(a - b) < e }
check(near(Sample(report: report(c.zero), calibration: c)!.total, 0, 0.01), "0 kg")
check(near(Sample(report: report(c.kg17), calibration: c)!.total, 68, 0.1), "4 x 17 kg = 68")
check(near(Sample(report: report(c.kg34), calibration: c)!.total, 136, 0.2), "4 x 34 kg = 136")
let mid = (0..<4).map { (c.kg17[$0] + c.kg34[$0]) / 2 }
check(near(Sample(report: report(mid), calibration: c)!.total, 102, 0.2), "entre deux points = 102")
let cold = Sample(report: report(c.kg17, temp: 0x18), calibration: c)!.total, ref = Sample(report: report(c.kg17), calibration: c)!.total
check(near(cold / ref, 1.0007, 1e-6), "un degré plus froid : +0,07 %")
let s = Sample(report: report(c.zero, battery: 0x79, button: 8), calibration: c)!
check(s.battery == 2 && s.button, "piles et bouton")
check(Sample(report: report([0, 0, 0, 0]), calibration: c) == nil && Sample(report: [0x30, 0, 0], calibration: c) == nil, "rapports sans données ignorés")

// Pesées simulées : décalage à vide de 0,6 kg, oscillation du corps, 60 mesures par seconde.
func run(_ w: inout Weigher, from: Double, seconds: Double, kg: (Double) -> Double, noise: Double = 0.15) -> [Double] {
    stride(from: 0, to: seconds, by: 1 / 60.0).compactMap { t in
        let k = kg(t) + (kg(t) > 5 ? noise * sin(t * 7) : 0)
        return w.add(Sample(kg: [0.25 * k + 0.1, 0.25 * k + 0.2, 0.25 * k + 0.1, 0.25 * k + 0.2]), at: from + t)
    }
}
var w = Weigher()
check(run(&w, from: 0, seconds: 2) { _ in 0 }.isEmpty && !w.needsTare && near(w.total, 0, 0.001), "zéro automatique à vide")
var got = run(&w, from: 2, seconds: 8) { min(1, $0 / 0.8) * 72.4 }
check(got.count == 1 && near(got[0], 72.4, 0.1), "une pesée, 72,4 kg (obtenu \(got))")
check(run(&w, from: 10, seconds: 20) { _ in 72.4 }.isEmpty, "rester dessus n'enregistre pas deux fois")
_ = run(&w, from: 30, seconds: 3) { _ in 0 }
got = run(&w, from: 33, seconds: 6) { _ in 65 }
check(got.count == 1 && near(got[0], 65, 0.1), "redescendre puis remonter : nouvelle pesée")
w = Weigher(); _ = run(&w, from: 0, seconds: 2) { _ in 0 }
check(run(&w, from: 2, seconds: 8, kg: { 70 + 3 * sin($0 * 3) }).isEmpty, "poids agité : pas d'enregistrement")
w = Weigher(); _ = run(&w, from: 0, seconds: 2) { _ in 0 }
check(run(&w, from: 2, seconds: 6) { _ in 7 }.isEmpty, "objet de 7 kg : pas d'enregistrement")
w = Weigher(); got = run(&w, from: 0, seconds: 6) { _ in 80 }
check(got.count == 1 && near(got[0], 80.6, 0.1), "déjà dessus à la connexion : pesée sans zéro")

// Fichier.
let f = FileManager.default.temporaryDirectory.appendingPathComponent("balance-\(UUID()).csv"), day = 86400.0
let t0 = Date(timeIntervalSince1970: 1_798_000_000)
var st = try! Store(file: f)
for i in [2, 0, 1] { try! st.add(Measure(date: t0 + Double(i) * day, kg: 70.04 + Double(i))) }
st = try! Store(file: f)
check(st.all.map(\.kg) == [70.0, 71.0, 72.0] && st.all[0].date == t0, "enregistrer, trier, relire")
try! st.remove(st.all[1]); check(try! Store(file: f).all.count == 2, "supprimer")
let before = try! String(contentsOf: f, encoding: .utf8); try! (before + "n'importe quoi\n").write(to: f, atomically: true, encoding: .utf8)
check((try? Store(file: f)) == nil, "fichier abîmé signalé, pas écrasé")
try! "date;poids_kg\r\n2026-12-28T08:00:00+01:00;71,5\r\n".write(to: f, atomically: true, encoding: .utf8)
check(try! Store(file: f).all.first?.kg == 71.5, "fichier réenregistré par Excel (virgule)")
try? FileManager.default.removeItem(at: f)
let line = (0..<40).map { Measure(date: t0 + Double($0) * day, kg: 80 - 0.1 * Double($0)) }
check(near(Trend.change(line, days: 30)!, -3, 0.001), "évolution sur 30 jours")
check(Trend.change(Array(line.prefix(5)), days: 30) == nil, "pas d'évolution sans recul")
// Garmin : fichier FIT relu octet par octet, suivi des envois, réponses du service.
check(Fit.crc(Array("123456789".utf8)) == 0xBB3D, "somme de contrôle FIT (CRC-16/ARC)")
let two = [Measure(date: Date(timeIntervalSince1970: 1_798_441_200), kg: 71.5), Measure(date: Date(timeIntervalSince1970: 1_798_527_600), kg: 71.3)]
let fit = [UInt8](Fit.weights(two))
check(Array(fit[8..<12]) == Array(".FIT".utf8) && Int(fit[4]) | Int(fit[5]) << 8 == fit.count - 16, "en-tête FIT")
check(Fit.crc(fit) == 0 && Fit.crc(Array(fit[0..<14])) == 0, "sommes de contrôle du fichier FIT")
let last = Array(fit.suffix(9))
let sec = (1...4).reduce(0) { $0 | Int(last[$1]) << (8 * ($1 - 1)) } + 631_065_600
check(last[0] == 1 && sec == 1_798_527_600 && Int(last[5]) | Int(last[6]) << 8 == 7130, "date et poids dans le fichier FIT")
check(Fit.weights(two) == Fit.weights(two), "même fichier pour un renvoi")
var book = Ledger()
check(book.pending(two).isEmpty, "rien ne part sans connexion à Garmin")
book.enabled = true; book.since = two[1].date
check(book.pending(two) == [two[1]] && book.older(two) == [two[0]], "seules les mesures après la connexion partent")
book.sent = [Ledger.key(two[1])]
check(book.pending(two).isEmpty, "une mesure ne part qu'une fois")
check(try! JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(Ledger())) == Ledger(), "suivi des envois relu")
let dup = #"{"detailedImportResult":{"failures":[{"messages":[{"code":202,"content":"Duplicate Activity."}]}]}}"#
let ko = #"{"detailedImportResult":{"failures":[{"messages":[{"code":1,"content":"Bad file"}]}]}}"#
check(Reply(status: 201, body: "{}") == .accepted && Reply(status: 409, body: "") == .accepted && Reply(status: 201, body: dup) == .accepted, "envoi accepté ou déjà présent")
check(Reply(status: 201, body: ko) != .accepted && Reply(status: 500, body: "") != .accepted, "refus de Garmin détecté")
// Autres services : requêtes, autorisation, réponses.
let paris = TimeZone(identifier: "Europe/Zurich")!, key = Credential(key: "K", client: "id", secret: "s&=", access: "A", refresh: "R")
let trio = [Measure(date: Date(timeIntervalSince1970: 1_798_441_200), kg: 71.5), Measure(date: Date(timeIntervalSince1970: 1_798_455_600), kg: 71.9), Measure(date: Date(timeIntervalSince1970: 1_798_527_600), kg: 71.3)]
func body(_ d: Delivery) -> String { String(decoding: d.request.httpBody ?? Data(), as: UTF8.self) }
let iv = Service.intervals.deliveries([trio[0], trio[2]], all: trio, key, zone: paris)
check(iv.count == 1 && body(iv[0]) == #"[{"id":"2026-12-28","weight":71.9},{"id":"2026-12-29","weight":71.3}]"#, "Intervals.icu : dernière mesure de chaque jour \(iv.map(body))")
check(iv[0].request.value(forHTTPHeaderField: "Authorization") == "Basic QVBJX0tFWTpL", "Intervals.icu : clé")
let rz = Service.runalyze.deliveries(trio, all: trio, key, zone: paris)
check(rz.count == 3 && body(rz[0]) == #"{"date_time":"2026-12-28T08:00:00+01:00","weight":71.5}"#, "Runalyze : heure locale \(body(rz[0]))")
let gg = Service.google.deliveries([trio[0]], all: trio, key, zone: paris)
check(body(gg[0]) == #"{"weight":{"sampleTime":{"physicalTime":"2026-12-28T08:00:00+01:00","utcOffset":"3600s"},"weightGrams":71500}}"#, "Google Health : grammes et décalage horaire")
for s in [Service.strava, .wahoo] {
    let d = s.deliveries([trio[0]], all: trio, key)
    check(d.count == 1 && body(d[0]) == (s == .strava ? "weight=71.3" : "user%5Bweight%5D=71.3") && d[0].covers == [trio[0]], "\(s.name) : seulement le poids le plus récent")
}
check(Service.allCases.allSatisfy { $0.deliveries([], all: trio, key).isEmpty }, "rien à envoyer, aucune requête")
check(OAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "PKCE, exemple de la RFC 7636")
check(OAuth.callback("GET /?state=x&code=a%2Fb HTTP/1.1\r\nHost: y\r\n") == ["state": "x", "code": "a/b"] && OAuth.callback("GET /favicon.ico HTTP/1.1") == nil && OAuth.callback("") == nil, "retour du navigateur")
let renewed = OAuth.read(Data(#"{"access_token":"B","expires_in":3600}"#.utf8), into: key)
check(renewed?.access == "B" && renewed?.refresh == "R" && OAuth.read(Data("{}".utf8), into: key) == nil, "renouvellement de l'accès")
check(Http.form(["a": "s&=+ é"]) == "a=s%26%3D%2B%20%C3%A9", "caractères spéciaux d'un code secret")
check(Service.google.problem(status: 200, body: Data(#"{"done":true,"error":{"code":3}}"#.utf8)) != nil && Service.google.problem(status: 200, body: Data(#"{"done":true}"#.utf8)) == nil, "Google Health : refus caché dans une réponse 200")
let many = (0..<600).map { Measure(date: t0 + Double($0) * day, kg: 70) }
let files = Withings.files(many)
check(files.count == 3 && files.allSatisfy { $0.split(separator: "\n").count <= 300 } && Withings.files([trio[0]], zone: paris) == ["Date,Weight\n2026-12-28 08:00:00,71.5\n"], "Withings : 300 lignes au plus par fichier")
check(Unit.kg.text(71.54) == "71.5 kg" && Unit.lb.text(71.5) == "157.6 lb" && Unit.lb.text(500) == "1102.3 lb", "kilos et livres")
check(Unit.lb.change(-1) == "−2.2 lb" && Unit.kg.change(0.3) == "+0.3 kg" && Unit.kg.change(0.01) == "0.0 kg" && Unit.lb.other == .kg, "écart avec son signe")
print(failures == 0 ? "Tout passe." : "\(failures) échec(s)"); exit(failures == 0 ? 0 : 1)
