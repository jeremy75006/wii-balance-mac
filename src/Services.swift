// SPDX-License-Identifier: GPL-2.0-or-later
// Catalogue des services et requêtes qui leur envoient le poids. Calculs purs, sans réseau.
import CryptoKit
import Foundation

enum Service: String, CaseIterable, Identifiable {
    case garmin, google, intervals, runalyze, strava, wahoo, withings
    var id: Self { self }
    enum Access { case page, key, oauth, file }

    var name: String {
        switch self {
        case .garmin: "Garmin Connect"
        case .google: "Fitbit (Google Health)"
        case .intervals: "Intervals.icu"
        case .runalyze: "Runalyze"
        case .strava: "Strava"
        case .wahoo: "Wahoo"
        case .withings: "Withings (fichier)"
        }
    }
    var access: Access {
        switch self {
        case .garmin: .page
        case .intervals, .runalyze: .key
        case .google, .strava, .wahoo: .oauth
        case .withings: .file
        }
    }
    /// Ces services ne gardent que le poids actuel du profil, sans historique.
    var currentOnly: Bool { self == .strava || self == .wahoo }

    /// Page où l'utilisateur crée sa clé ou son accès.
    var setup: URL? {
        switch self {
        case .garmin: nil
        case .google: URL(string: "https://developers.google.com/health/setup")
        case .intervals: URL(string: "https://intervals.icu/settings")
        case .runalyze: URL(string: "https://runalyze.com/settings/personal-api")
        case .strava: URL(string: "https://www.strava.com/settings/api")
        case .wahoo: URL(string: "https://developers.wahooligan.com/applications")
        case .withings: URL(string: "https://support.withings.com/hc/en-us/articles/201491477")
        }
    }
    var steps: [String] {
        switch self {
        case .garmin, .withings: []
        case .intervals: ["Ouvre les réglages d'Intervals.icu, rubrique « Developer Settings ».", "Crée une clé API et colle-la ici."]
        case .runalyze: ["Ouvre les réglages « Personal API » de Runalyze.", "Crée un jeton avec le droit « health_metrics_write » et colle-le ici."]
        case .strava: ["Strava demande un abonnement payant pour cet accès.", "Ouvre la page API de Strava et crée ton application, avec « 127.0.0.1 » comme domaine de rappel.", "Colle ici son identifiant (Client ID) et son code secret (Client Secret)."]
        case .wahoo: ["Ouvre le portail développeur de Wahoo et crée une application « Sandbox » avec les droits user_read et user_write.", "Adresse de rappel (Redirect URI) : \(OAuth.redirect)", "Colle ici son identifiant et son code secret."]
        case .google: ["Suis le guide de Google : crée un projet et active « Google Health API ».", "Crée un identifiant OAuth de type « Application de bureau » et ajoute-toi aux utilisateurs de test.", "Colle ici l'identifiant client et le code secret.", "Tant que ton projet Google reste en mode « Test », il faudra te reconnecter tous les 7 jours."]
        }
    }
}

/// Ce qui ouvre l'accès à un service. Gardé dans le trousseau du Mac, jamais dans un fichier.
struct Credential: Codable, Equatable {
    var key = "", client = "", secret = ""
    var access = "", refresh = "", expires = Date.distantPast
}

enum OAuth {
    static let port: UInt16 = 8723
    static let redirect = "http://127.0.0.1:8723/"

    static func random() -> String { url64(Data((0..<32).map { _ in UInt8.random(in: 0...255) })) }
    static func challenge(_ verifier: String) -> String { url64(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    private static func url64(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func scope(_ s: Service) -> String {
        switch s {
        case .strava: "profile:write"
        case .wahoo: "user_read user_write"
        case .google: "https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.writeonly"
        default: ""
        }
    }
    static func authorize(_ s: Service, client: String, state: String, verifier: String) -> URL {
        var c = URLComponents(string: s == .strava ? "https://www.strava.com/oauth/authorize" : s == .wahoo ? "https://api.wahooligan.com/oauth/authorize" : "https://accounts.google.com/o/oauth2/v2/auth")!
        var q = ["client_id": client, "redirect_uri": redirect, "response_type": "code", "scope": scope(s), "state": state]
        if s != .strava { q["code_challenge"] = challenge(verifier); q["code_challenge_method"] = "S256" }
        if s == .google { q["access_type"] = "offline"; q["prompt"] = "consent" }
        c.percentEncodedQuery = Http.form(q)
        return c.url!
    }
    static func token(_ s: Service, _ c: Credential, code: String? = nil, verifier: String = "") -> URLRequest {
        let u = s == .strava ? "https://www.strava.com/api/v3/oauth/token" : s == .wahoo ? "https://api.wahooligan.com/oauth/token" : "https://oauth2.googleapis.com/token"
        var q = ["client_id": c.client, "client_secret": c.secret]
        if let code {
            q["grant_type"] = "authorization_code"; q["code"] = code; q["redirect_uri"] = redirect
            if s != .strava { q["code_verifier"] = verifier }
        } else { q["grant_type"] = "refresh_token"; q["refresh_token"] = c.refresh }
        return Http.request("POST", u, form: q)
    }
    /// Google ne renvoie pas toujours un nouveau jeton de renouvellement : l'ancien reste alors valable.
    static func read(_ body: Data, into c: Credential, now: Date = Date()) -> Credential? {
        guard let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], let a = j["access_token"] as? String, !a.isEmpty else { return nil }
        var n = c
        n.access = a; n.refresh = j["refresh_token"] as? String ?? c.refresh
        n.expires = now.addingTimeInterval((j["expires_in"] as? Double ?? 3600) - 120)
        return n
    }
    /// Lit « GET /?code=…&state=… HTTP/1.1 ».
    static func callback(_ request: String) -> [String: String]? {
        let p = request.prefix { !$0.isNewline }.split(separator: " ")
        guard p.count >= 2, p[0] == "GET", let c = URLComponents(string: "http://x" + p[1]), c.path == "/", let q = c.queryItems else { return nil }
        return Dictionary(q.map { ($0.name, ($0.value ?? "").replacingOccurrences(of: "+", with: " ")) }) { a, _ in a }
    }
}

enum Http {
    static func form(_ q: [String: String]) -> String {
        let ok = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return q.sorted { $0.key < $1.key }.map { "\($0.key.addingPercentEncoding(withAllowedCharacters: ok)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: ok)!)" }.joined(separator: "&")
    }
    static func request(_ method: String, _ url: String, form q: [String: String]? = nil, json: Any? = nil, headers: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!, timeoutInterval: 30)
        r.httpMethod = method
        if let q { r.httpBody = Data(form(q).utf8); r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type") }
        if let json { r.httpBody = try? JSONSerialization.data(withJSONObject: json, options: .sortedKeys); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }
}

/// Une requête, et les mesures qui sont chez le service une fois qu'elle a réussi.
struct Delivery { var request: URLRequest, covers: [Measure] }

extension Service {
    private func headers(_ c: Credential) -> [String: String] {
        switch self {
        case .intervals: ["Authorization": "Basic " + Data("API_KEY:\(c.key)".utf8).base64EncodedString()]
        case .runalyze: ["token": c.key]
        default: ["Authorization": "Bearer " + c.access]
        }
    }

    /// Vérifie une clé sans rien écrire.
    func check(_ c: Credential) -> URLRequest {
        Http.request("GET", self == .intervals ? "https://intervals.icu/api/v1/athlete/0" : "https://runalyze.com/api/v1/ping", headers: headers(c))
    }

    /// `all` sert à garder la dernière mesure du jour, ou la dernière tout court, là où le service n'en retient qu'une.
    func deliveries(_ pending: [Measure], all: [Measure], _ c: Credential, zone: TimeZone = .current) -> [Delivery] {
        guard !pending.isEmpty, let last = (all + pending).max(by: { $0.date < $1.date }) else { return [] }
        let h = headers(c), number = { (kg: Double) in String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), kg) }
        let iso = ISO8601DateFormatter(); iso.timeZone = zone
        switch self {
        case .garmin, .withings: return []
        case .strava: return [Delivery(request: Http.request("PUT", "https://www.strava.com/api/v3/athlete", form: ["weight": number(last.kg)], headers: h), covers: pending)]
        case .wahoo: return [Delivery(request: Http.request("PUT", "https://api.wahooligan.com/v1/user", form: ["user[weight]": number(last.kg)], headers: h), covers: pending)]
        case .intervals:
            let day = { (m: Measure) in String(iso.string(from: m.date).prefix(10)) }
            let days = Set(pending.map(day))
            var kept: [String: Measure] = [:]
            for m in (all + pending).sorted(by: { $0.date < $1.date }) where days.contains(day(m)) { kept[day(m)] = m }
            let rows: [[String: Any]] = kept.sorted { $0.key < $1.key }.map { ["id": $0.key, "weight": NSDecimalNumber(string: number($0.value.kg))] }
            return [Delivery(request: Http.request("PUT", "https://intervals.icu/api/v1/athlete/0/wellness-bulk", json: rows, headers: h), covers: pending)]
        case .runalyze:
            return pending.map { Delivery(request: Http.request("POST", "https://runalyze.com/api/v1/metrics/bodyComposition", json: ["date_time": iso.string(from: $0.date), "weight": NSDecimalNumber(string: number($0.kg))], headers: h), covers: [$0]) }
        case .google:
            return pending.map { m in
                let time: [String: Any] = ["physicalTime": iso.string(from: m.date), "utcOffset": "\(zone.secondsFromGMT(for: m.date))s"]
                let weight: [String: Any] = ["sampleTime": time, "weightGrams": Int((m.kg * 1000).rounded())]
                return Delivery(request: Http.request("POST", "https://health.googleapis.com/v4/users/me/dataTypes/weight/dataPoints", json: ["weight": weight], headers: h), covers: [m])
            }
        }
    }

    /// nil si le service a accepté, sinon l'explication.
    func problem(status: Int, body: Data) -> String? {
        if (200..<300).contains(status) {
            let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            return self == .google && j?["error"] != nil ? "\(name) a refusé la mesure" : nil
        }
        switch status {
        case 402: return "\(name) demande un abonnement pour cet accès"
        case 403: return self == .strava ? "Strava refuse l'accès : abonnement ou autorisation manquante" : "\(name) refuse l'accès : vérifie les droits donnés à Balance"
        case 429: return "\(name) demande de patienter, nouvel essai plus tard"
        case 500...: return "\(name) est en panne (erreur \(status))"
        default: return "\(name) a répondu par l'erreur \(status)"
        }
    }
}

enum Withings {
    /// Fichiers d'import de 300 lignes au plus, en-tête compris.
    static func files(_ m: [Measure], zone: TimeZone = .current) -> [String] {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return stride(from: 0, to: m.count, by: 299).map { i in
            (["Date,Weight"] + m[i..<min(i + 299, m.count)].map { "\(f.string(from: $0.date)),\(String(format: "%.1f", locale: f.locale, $0.kg))" }).joined(separator: "\n") + "\n"
        }
    }
}
