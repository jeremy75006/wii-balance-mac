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
                Text("Send to").font(.headline)
                Picker("Service", selection: $chosen) {
                    ForEach(Service.allCases) { s in Text(hub[s].ledger.enabled ? "\(s.name) ✓" : s.name).tag(s) }
                }.pickerStyle(.menu).labelsHidden().fixedSize()
                Spacer()
                let bad = hub.trouble(except: chosen)
                if let first = bad.first {
                    Button { chosen = first } label: { Label("Needs attention: \(bad.map(\.name).joined(separator: ", "))", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }.buttonStyle(.borderless)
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
                text(demo ? "Disabled in demo mode" : "Not connected", chosen.currentOnly ? "Your current weight can be updated there at each weighing." : "Each new measurement can be sent there automatically.")
                Button("Connect \(name)…") { connect() }
            case .connecting:
                ProgressView().controlSize(.small)
                if let g = link as? Garmin {
                    text("Connecting", "Use the Garmin window to sign in.")
                    Button("Show window") { g.show() }
                } else {
                    text("Connecting", chosen.access == .oauth ? "Give your permission in your browser." : "Checking the key…")
                    Button("Cancel") { (link as? Cloud)?.cancel() }
                }
            case .sending:
                ProgressView().controlSize(.small)
                text("Sending…", name)
            case .idle:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                text("Connected", chosen.currentOnly ? "Your weight is updated there at each weighing." : "New measurements are sent automatically.")
                if link.older > 0 { Button(link.older == 1 ? "Send the previous measurement" : "Send the \(link.older) previous measurements") { link.sendHistory() } }
                Button("Disconnect") { link.disconnect() }
            case .login:
                warning
                text("\(name) needs you to sign in again", waiting)
                Button("Reconnect…") { reconnect() }
                Button("Disconnect") { link.disconnect() }
            case .failed(let why):
                warning
                text(why, waiting)
                if let g = link as? Garmin { Button("Show Garmin") { g.show() } }
                if link.ledger.enabled { Button("Retry") { link.flush() }; Button("Disconnect") { link.disconnect() } } else { Button("Connect \(name)…") { connect() } }
            }
        }
    }

    @ViewBuilder private func withings(_ w: WithingsFile) -> some View {
        if case .failed(let why) = w.state { warning; text(why, "") } else {
            text("File import", "Withings does not accept automatic sending. Balance prepares a file in kg to upload on their website: Settings, “Import my data”.")
        }
        if let u = chosen.setup { Button("Instructions") { NSWorkspace.shared.open(u) } }
        let n = w.fresh.count
        Button(n == 0 ? "Create the full file again" : n == 1 ? "Create the file (1 measurement)" : "Create the file (\(n) measurements)") { w.export() }.disabled(count == 0)
    }

    private func connect() { if let g = link as? Garmin { g.connect() } else { entry.asking = true } }
    private func reconnect() { if let c = link as? Cloud, c.canReauthorize { c.connect(nil); if c.state == .login { entry.asking = true } } else { connect() } }
    private var waiting: String { let n = link.pending; return n == 0 ? "No measurement waiting." : n == 1 ? "1 measurement waiting, kept on this Mac." : "\(n) measurements waiting, kept on this Mac." }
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
            Text("Connect \(s.name)").font(.title2.bold())
            ForEach(Array(s.steps.enumerated()), id: \.offset) { i, t in
                HStack(alignment: .firstTextBaseline) { Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary); Text(t).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
            if let u = s.setup { Button("Open the \(s == .google ? "Google" : s.name) page") { NSWorkspace.shared.open(u) } }
            if s.access == .key { SecureField("API key", text: $entry.c.key) } else {
                TextField("Client ID", text: $entry.c.client)
                SecureField("Client Secret", text: $entry.c.secret)
            }
            Text("Kept in your Mac's keychain and only sent to \(s == .google ? "Google" : s.name).").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") { cloud.connect(clean); dismiss() }.keyboardShortcut(.defaultAction).disabled(!complete)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 480)
    }
    private var clean: Credential {
        let t = { (x: String) in x.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Credential(key: t(entry.c.key), client: t(entry.c.client), secret: t(entry.c.secret))
    }
    private var complete: Bool { s.access == .key ? !clean.key.isEmpty : !clean.client.isEmpty && !clean.secret.isEmpty }
}
