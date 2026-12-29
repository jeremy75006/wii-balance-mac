// SPDX-License-Identifier: GPL-2.0-or-later
// Bas de la fenêtre : menu des services, état de la connexion choisie et bouton pour se connecter.
import SwiftUI

/// `@State` demande Xcode ; un petit objet suffit avec les seuls outils en ligne de commande.
@MainActor final class Entry: ObservableObject { @Published var asking = false; @Published var c = Credential() }

/// `count` change à chaque mesure et rafraîchit la ligne.
struct ServicesRow: View {
    @ObservedObject var hub: Hub
    let count: Int
    @AppStorage("service") private var chosen = Service.garmin
    @StateObject private var entry = Entry()

    private var link: Link { hub[chosen] }
    private var name: String { chosen.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Envoyer vers").font(.headline)
                Picker("Service", selection: $chosen) {
                    ForEach(Service.allCases) { s in Text(hub[s].ledger.enabled ? "\(s.name) ✓" : s.name).tag(s) }
                }.pickerStyle(.menu).labelsHidden().fixedSize()
                Spacer()
                let bad = hub.trouble(except: chosen)
                if let first = bad.first {
                    Button { chosen = first } label: { Label("À revoir : \(bad.map(\.name).joined(separator: ", "))", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }.buttonStyle(.borderless)
                }
            }
            HStack(spacing: 10) { status }.disabled(demo)
        }
        .sheet(isPresented: $entry.asking) { if let c = link as? Cloud { AccessSheet(cloud: c) } }
    }

    @ViewBuilder private var status: some View {
        if let w = link as? WithingsFile { withings(w) } else {
            switch link.state {
            case .off:
                text(demo ? "Désactivé en démonstration" : "Pas connecté", chosen.currentOnly ? "Ton poids actuel peut y être mis à jour à chaque pesée." : "Chaque nouvelle pesée peut y être envoyée automatiquement.")
                Button("Connecter \(name)…") { connect() }
            case .connecting:
                ProgressView().controlSize(.small)
                if let g = link as? Garmin {
                    text("Connexion", "Connecte-toi dans la fenêtre de Garmin.")
                    Button("Afficher la fenêtre") { g.show() }
                } else {
                    text("Connexion", chosen.access == .oauth ? "Donne ton accord dans ton navigateur." : "Vérification de la clé…")
                    Button("Annuler") { (link as? Cloud)?.cancel() }
                }
            case .sending:
                ProgressView().controlSize(.small)
                text("Envoi en cours…", name)
            case .idle:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                text("Connecté", chosen.currentOnly ? "Ton poids y est mis à jour à chaque pesée." : "Tes nouvelles pesées sont envoyées automatiquement.")
                if link.older > 0 { Button(link.older == 1 ? "Envoyer la mesure précédente" : "Envoyer les \(link.older) mesures précédentes") { link.sendHistory() } }
                Button("Déconnecter") { link.disconnect() }
            case .login:
                warning
                text("\(name) demande une nouvelle connexion", waiting)
                Button("Se reconnecter…") { reconnect() }
                Button("Déconnecter") { link.disconnect() }
            case .failed(let why):
                warning
                text(why, waiting)
                if let g = link as? Garmin { Button("Voir Garmin") { g.show() } }
                if link.ledger.enabled { Button("Réessayer") { link.flush() }; Button("Déconnecter") { link.disconnect() } } else { Button("Connecter \(name)…") { connect() } }
            }
        }
    }

    @ViewBuilder private func withings(_ w: WithingsFile) -> some View {
        if case .failed(let why) = w.state { warning; text(why, "") } else {
            text("Import par fichier", "Withings n'accepte pas l'envoi automatique. Balance prépare un fichier en kg, à déposer sur leur site : Réglages, « Import my data ».")
        }
        if let u = chosen.setup { Button("Mode d'emploi") { NSWorkspace.shared.open(u) } }
        let n = w.fresh.count
        Button(n == 0 ? "Refaire le fichier complet" : n == 1 ? "Créer le fichier (1 mesure)" : "Créer le fichier (\(n) mesures)") { w.export() }.disabled(count == 0)
    }

    private func connect() { if let g = link as? Garmin { g.connect() } else { entry.asking = true } }
    private func reconnect() { if let c = link as? Cloud, c.canReauthorize { c.connect(nil); if c.state == .login { entry.asking = true } } else { connect() } }
    private var waiting: String { let n = link.pending; return n == 0 ? "Aucune mesure en attente." : n == 1 ? "1 mesure en attente, gardée sur ce Mac." : "\(n) mesures en attente, gardées sur ce Mac." }
    private var warning: some View { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
    private func text(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(title).font(.headline); Text(detail).font(.callout).foregroundStyle(.secondary) }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Demande la clé, ou l'identifiant d'application, que l'utilisateur a créé chez le service.
struct AccessSheet: View {
    let cloud: Cloud
    @Environment(\.dismiss) private var dismiss
    @StateObject private var entry = Entry()
    private var s: Service { cloud.service }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connecter \(s.name)").font(.title2.bold())
            ForEach(Array(s.steps.enumerated()), id: \.offset) { i, t in
                HStack(alignment: .firstTextBaseline) { Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary); Text(t).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
            if let u = s.setup { Button("Ouvrir la page de \(s == .google ? "Google" : s.name)") { NSWorkspace.shared.open(u) } }
            if s.access == .key { SecureField("Clé API", text: $entry.c.key) } else {
                TextField("Identifiant (Client ID)", text: $entry.c.client)
                SecureField("Code secret (Client Secret)", text: $entry.c.secret)
            }
            Text("Gardé dans le trousseau de ton Mac et envoyé seulement à \(s == .google ? "Google" : s.name).").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connecter") { cloud.connect(clean); dismiss() }.keyboardShortcut(.defaultAction).disabled(!complete)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 480)
    }
    private var clean: Credential {
        let t = { (x: String) in x.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Credential(key: t(entry.c.key), client: t(entry.c.client), secret: t(entry.c.secret))
    }
    private var complete: Bool { s.access == .key ? !clean.key.isEmpty : !clean.client.isEmpty && !clean.secret.isEmpty }
}
