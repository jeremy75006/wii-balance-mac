// SPDX-License-Identifier: GPL-2.0-or-later
// Envoi par l'interface officielle de chaque service, avec une clé personnelle ou une autorisation donnée dans le navigateur.
import AppKit
import Network
import Security

/// Trousseau du Mac.
struct Vault {
    var load: (Service) -> Credential?, save: (Service, Credential?) -> Bool

    static let keychain = Vault(load: { s in
        var q = query(s), out: CFTypeRef?
        q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(Credential.self, from: d)
    }, save: { s, c in
        guard let c else { let r = SecItemDelete(query(s) as CFDictionary); return r == errSecSuccess || r == errSecItemNotFound }
        guard let d = try? JSONEncoder().encode(c) else { return false }
        let r = SecItemUpdate(query(s) as CFDictionary, [kSecValueData: d] as CFDictionary)
        guard r == errSecItemNotFound else { return r == errSecSuccess }
        var q = query(s)
        q[kSecValueData] = d; q[kSecAttrLabel] = "Balance : \(s.name)"
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    })
    private static func query(_ s: Service) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.balance", kSecAttrAccount: s.rawValue] }
}

/// Reçoit, sur ce Mac seulement, le retour du navigateur après l'autorisation.
@MainActor final class Callback {
    private var listener: NWListener?, done: (([String: String]?) -> Void)?

    func wait(state: String, ready: @escaping () -> Void) async -> [String: String]? {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: OAuth.port)!)
        p.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: p) else { return nil }
        listener = l
        return await withCheckedContinuation { c in
            done = { c.resume(returning: $0) }
            l.stateUpdateHandler = { [weak self] s in
                MainActor.assumeIsolated { switch s { case .ready: ready(); case .failed, .waiting: self?.finish(nil); default: break } }
            }
            l.newConnectionHandler = { [weak self] n in
                n.start(queue: .main)
                n.receive(minimumIncompleteLength: 1, maximumLength: 16384) { d, _, _, _ in
                    let q = d.flatMap { OAuth.callback(String(decoding: $0, as: UTF8.self)) }, mine = q?["state"] == state
                    let text = !mine ? "Page inconnue." : q?["code"] != nil ? "C'est fait. Tu peux fermer cette page et revenir dans Balance." : "Autorisation refusée. Tu peux fermer cette page."
                    let page = "<!DOCTYPE html><meta charset=utf-8><title>Balance</title><p style='font:20px system-ui;margin:3em'>\(text)</p>"
                    let head = "HTTP/1.1 \(mine ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n"
                    n.send(content: Data((head + page).utf8), completion: .contentProcessed { _ in
                        n.cancel()
                        if mine { MainActor.assumeIsolated { self?.finish(q) } }
                    })
                }
            }
            l.start(queue: .main)
        }
    }
    func finish(_ q: [String: String]?) { listener?.cancel(); listener = nil; let d = done; done = nil; d?(q) }
}

@MainActor final class Cloud: Link {
    private let vault: Vault, browse: (URL) -> Void, reroute: (URLRequest) -> URLRequest
    private let session = URLSession(configuration: .ephemeral)
    private var credential: Credential?, callback: Callback?, busy = false, again = false, attempt = 0

    /// `browse` et `reroute` sont remplacés dans les essais, qui ne contactent aucun vrai service.
    init(_ s: Service, file: URL, vault: Vault = .keychain, browse: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         reroute: @escaping (URLRequest) -> URLRequest = { $0 }, measures: @escaping () -> [Measure]) {
        self.vault = vault; self.browse = browse; self.reroute = reroute
        super.init(s, file: file, measures: measures)
    }

    // MARK: actions

    /// Sans nouvelle clé, reprend celle du trousseau.
    func connect(_ new: Credential?) {
        guard !busy else { return }
        guard let c = new ?? stored() else { state = .login; return }
        attempt += 1; let mine = attempt
        busy = true; state = .connecting
        Task {
            let r = service.access == .key ? await verify(c) : await authorize(c)
            guard mine == attempt else { return }                              // annulé entre-temps
            busy = false
            switch r {
            case .failure(let e): state = .failed(e.text)
            case .success(let c):
                guard keep(c) else { state = .failed("Le trousseau du Mac a refusé d'enregistrer l'accès"); return }
                do { try enable(); state = .idle; flush() } catch { state = .failed("Connexion non enregistrée : \(error.localizedDescription)") }
            }
        }
    }
    func cancel() {
        guard state == .connecting else { return }
        attempt += 1; busy = false; callback?.finish(nil); callback = nil
        state = ledger.enabled ? .login : .off
    }
    /// Un accès refusé après coup peut être renouvelé sans ressaisir la clé.
    var canReauthorize: Bool { service.access == .oauth && ledger.enabled }

    override func disconnect() {
        guard !busy else { return }
        guard vault.save(service, nil) else { state = .failed("Le trousseau du Mac a refusé d'effacer l'accès"); return }
        credential = nil
        do { try change { $0.enabled = false; $0.since = .distantFuture }; state = .off } catch { state = .failed(error.localizedDescription) }
    }

    override func flush() {
        guard !busy else { again = true; return }
        let list = ledger.pending(measures())
        guard !list.isEmpty else { if ledger.enabled, case .failed = state { state = .idle }; return }
        busy = true; again = false; state = .sending
        Task {
            let r = await send(list)
            busy = false; state = r
            if again, r == .idle { flush() }
        }
    }

    // MARK: accès

    private struct Refusal: Error { var text: String }
    private func stored() -> Credential? { if credential == nil { credential = vault.load(service) }; return credential }
    private func keep(_ c: Credential) -> Bool { credential = c; return vault.save(service, c) }

    private func call(_ r: URLRequest) async -> (status: Int, body: Data)? {
        guard let (d, a) = try? await session.data(for: reroute(r)), let h = a as? HTTPURLResponse else { return nil }
        return (h.statusCode, d)
    }
    private var offline: String { "\(service.name) ne répond pas" }

    private func verify(_ c: Credential) async -> Result<Credential, Refusal> {
        guard let r = await call(service.check(c)) else { return .failure(Refusal(text: offline)) }
        if r.status == 401 || r.status == 403 { return .failure(Refusal(text: "\(service.name) ne reconnaît pas cette clé")) }
        return service.problem(status: r.status, body: r.body).map { .failure(Refusal(text: $0)) } ?? .success(c)
    }

    private func authorize(_ c: Credential) async -> Result<Credential, Refusal> {
        let secret = OAuth.random(), verifier = OAuth.random(), cb = Callback()
        callback = cb
        let page = OAuth.authorize(service, client: c.client, state: secret, verifier: verifier)
        guard let q = await cb.wait(state: secret, ready: { [browse] in browse(page) }) else { return .failure(Refusal(text: "Le retour du navigateur n'a pas pu être reçu (port \(OAuth.port))")) }
        guard let code = q["code"], !code.isEmpty else { return .failure(Refusal(text: "\(service.name) n'a pas donné l'autorisation")) }
        if service == .strava, let given = q["scope"], !given.contains("profile:write") { return .failure(Refusal(text: "Coche l'autorisation de modifier ton profil Strava")) }
        guard let r = await call(OAuth.token(service, c, code: code, verifier: verifier)) else { return .failure(Refusal(text: offline)) }
        guard (200..<300).contains(r.status), let n = OAuth.read(r.body, into: c) else { return .failure(Refusal(text: "\(service.name) refuse cet identifiant ou ce code secret")) }
        return .success(n)
    }

    private func renew(_ c: Credential) async -> LinkState? {
        guard let r = await call(OAuth.token(service, c)) else { return .failed(offline) }
        if (400..<500).contains(r.status), r.status != 429 { return .login }
        guard (200..<300).contains(r.status), let n = OAuth.read(r.body, into: c) else { return .failed(service.problem(status: r.status, body: r.body) ?? "Réponse de \(service.name) illisible") }
        return keep(n) ? nil : .failed("Le trousseau du Mac a refusé d'enregistrer l'accès")
    }

    private func send(_ list: [Measure]) async -> LinkState {
        guard var c = stored() else { return .login }
        if service.access == .oauth, c.expires < Date() {
            if let bad = await renew(c) { return bad }
            c = credential ?? c
        }
        for d in service.deliveries(list, all: measures(), c) {
            guard let r = await call(d.request) else { return .failed(offline) }
            if r.status == 401 { return .login }
            if let why = service.problem(status: r.status, body: r.body) { return .failed(why) }
            // Noté après chaque réponse : une panne au milieu ne renvoie pas ce qui est déjà arrivé.
            do { try change { $0.sent.formUnion(d.covers.map(Ledger.key)) } }
            catch { return .failed("Envoyé, mais le suivi n'a pas pu être enregistré : \(error.localizedDescription)") }
        }
        return .idle
    }
}

/// Withings n'accepte pas de poids venant d'une autre app, mais son site importe un fichier.
@MainActor final class WithingsFile: Link {
    var fresh: [Measure] { measures().filter { !ledger.sent.contains(Ledger.key($0)) } }

    func export() {
        let list = fresh.isEmpty ? measures() : fresh
        guard !list.isEmpty else { return }
        let dir = file.deletingLastPathComponent().appendingPathComponent("Withings"), fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for old in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where old.lastPathComponent.hasPrefix("withings-") && old.pathExtension == "csv" { try fm.removeItem(at: old) }
            var made: [URL] = []
            for (i, text) in Withings.files(list).enumerated() {
                let u = dir.appendingPathComponent("withings-\(i + 1).csv")
                try text.write(to: u, atomically: true, encoding: .utf8); made.append(u)
            }
            try change { $0.sent.formUnion(list.map(Ledger.key)) }
            state = .off
            NSWorkspace.shared.activateFileViewerSelecting(made)
        } catch { state = .failed("Fichier non créé : \(error.localizedDescription)") }
    }
}

/// Toutes les connexions. Chacune envoie de son côté ; le menu choisit celle qui est affichée.
@MainActor final class Hub: ObservableObject {
    let links: [Link]
    private var relay: [Any] = []

    init(folder: URL, measures: @escaping () -> [Measure]) {
        links = Service.allCases.map { s in
            let f = folder.appendingPathComponent("\(s.rawValue).json")
            switch s.access {
            case .page: return Garmin(file: f, measures: measures)
            case .file: return WithingsFile(s, file: f, measures: measures)
            case .key, .oauth: return Cloud(s, file: f, measures: measures)
            }
        }
        relay = links.map { $0.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() } }
    }
    subscript(_ s: Service) -> Link { links.first { $0.service == s }! }
    func flush() { links.forEach { $0.flush() } }
    func trouble(except s: Service) -> [Service] {
        links.filter { l in l.service != s && l.ledger.enabled && { if case .failed = l.state { true } else { l.state == .login } }() }.map(\.service)
    }
}
