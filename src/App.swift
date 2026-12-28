// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import Charts

let demo = CommandLine.arguments.contains("--demo")

@MainActor final class Model: ObservableObject {
    @Published var state = Board.State.absent
    @Published var phase = Weigher.Phase.empty
    @Published var kg = 0.0
    @Published var corners = [0.0, 0, 0, 0]
    @Published var battery: Int?
    @Published var measures: [Measure] = []
    @Published var message: String?
    @Published var pairing: String?
    @Published var doubtful: Measure?
    @Published var justSaved: Measure?
    @Published var picked: Date?

    /// nil en démonstration : des mesures inventées ne partent jamais chez Garmin.
    private(set) var garmin: Garmin?

    private let board = Board()
    private var weigher = Weigher(), store: Store?, pairer: Pairing?
    private var lastShown = 0.0, lastUse = ProcessInfo.processInfo.systemUptime, idle: Timer?

    static let file: URL = demo
        ? FileManager.default.temporaryDirectory.appendingPathComponent("balance-demo.csv")
        : URL.applicationSupportDirectory.appendingPathComponent("Balance/mesures.csv")

    init() {
        if demo { try? FileManager.default.removeItem(at: Self.file) }
        do { store = try Store(file: Self.file) } catch { message = "\(error.localizedDescription). Corrige le fichier puis relance Balance : rien ne sera enregistré d'ici là." }
        if demo { fillDemo() }
        measures = store?.all ?? []
        if demo { runDemo(); return }
        garmin = Garmin(file: Self.file.deletingLastPathComponent().appendingPathComponent("garmin.json")) { [weak self] in self?.measures ?? [] }
        garmin?.flush()
        board.onState = { [weak self] s in
            guard let self else { return }
            state = s
            if s == .ready { weigher = Weigher(); pairing = nil; message = nil; lastUse = ProcessInfo.processInfo.systemUptime }
            if s == .absent { phase = .empty; kg = 0; corners = [0, 0, 0, 0]; battery = nil }
        }
        board.onSample = { [weak self] in self?.take($0) }
        board.start()
        // Une planche oubliée allumée vide ses piles : on la coupe après 3 minutes sans personne dessus.
        idle = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .ready, ProcessInfo.processInfo.systemUptime - self.lastUse > 180 else { return }
                Pairing.disconnectBoard()
            }
        }
    }

    func take(_ s: Sample) {
        let now = ProcessInfo.processInfo.systemUptime
        let result = weigher.add(s, at: now)
        if weigher.total > 5 { lastUse = now }
        if let result { record(result) }
        guard result != nil || now - lastShown > 0.07 else { return }          // l'affichage n'a pas besoin de 60 images/s
        lastShown = now
        phase = weigher.phase; kg = weigher.total; corners = weigher.net; battery = s.battery
    }

    private func record(_ value: Double) {
        let m = Measure(date: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded()), kg: (value * 10).rounded() / 10)
        NSSound(named: "Glass")?.play()
        // Un gros écart vient souvent de quelqu'un d'autre, ou d'un sac : on demande.
        if let last = measures.last, abs(last.kg - m.kg) > max(4, m.date.timeIntervalSince(last.date) / 86400 * 0.3) { doubtful = m } else { save(m) }
    }
    func save(_ m: Measure) {
        doubtful = nil
        guard let store else { return }
        do { try store.add(m); measures = store.all; justSaved = m; garmin?.flush() } catch { message = "Mesure non enregistrée : \(error.localizedDescription)" }
    }
    func remove(_ m: Measure) {
        do { try store?.remove(m); measures = store?.all ?? []; if justSaved == m { justSaved = nil } } catch { message = "Suppression impossible : \(error.localizedDescription)" }
    }
    func tare() { weigher.requestTare() }

    func pair() {
        message = nil; pairing = "Presse maintenant le bouton rouge SYNC, sous le cache des piles."
        let p = Pairing(); pairer = p
        p.start(status: { [weak self] s in if s.hasPrefix("Recherche") == false { self?.pairing = s } }, done: { [weak self] error in
            guard let self else { return }
            pairer = nil
            if let error { pairing = nil; message = error; return }
            pairing = "Connexion à la planche…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                guard self.pairing != nil, self.state == .absent else { return }
                self.pairing = nil
                self.message = "La planche est appairée mais ne s'est pas connectée. Appuie sur son bouton de façade."
            }
        })
    }

    // MARK: démonstration, sans planche et sans toucher aux vraies mesures

    private func fillDemo() {
        for d in stride(from: 118, through: 1, by: -1) where d % 7 != 3 {
            let x = Double(118 - d)
            try? store?.add(Measure(date: Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - Double(d) * 86400).rounded()),
                                    kg: ((78.6 - 0.035 * x + 0.8 * sin(x / 16) + 0.55 * sin(x * 2.4)) * 10).rounded() / 10))
        }
    }
    private func runDemo() {
        state = .ready
        let start = ProcessInfo.processInfo.systemUptime
        idle = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let t = (ProcessInfo.processInfo.systemUptime - start).truncatingRemainder(dividingBy: 14)
                let k = t < 2 ? 0 : t < 9 ? min(1, (t - 2) / 0.7) * 74.3 + 0.12 * sin(t * 6) : 0
                let x = 0.04 * sin(t * 1.7) + 0.03, y = 0.05 * cos(t * 1.2)
                self?.take(Sample(kg: [k * (0.25 + x + y), k * (0.25 + x - y), k * (0.25 - x + y), k * (0.25 - x - y)], battery: 3))
            }
        }
    }
}

let kilo = { (v: Double) in v.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_CH"))) }
let signed = { (v: Double) in (abs(v) < 0.05 ? "" : v > 0 ? "+" : "−") + kilo(abs(v)) + " kg" }
let fr = Locale(identifier: "fr_CH")

enum Span: String, CaseIterable, Identifiable {
    case month = "1 mois", quarter = "3 mois", year = "1 an", all = "Tout"
    var id: Self { self }
    var days: Double? { switch self { case .month: 30; case .quarter: 91; case .year: 365; case .all: nil } }
}

struct ContentView: View {
    @ObservedObject var m: Model
    @AppStorage("span") private var span = Span.quarter

    var body: some View {
        HStack(spacing: 0) {
            weighing.frame(width: 320).padding(24).background(Color(nsColor: .underPageBackgroundColor).opacity(0.5))
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                history.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if let g = m.garmin { Divider(); GarminRow(g: g, count: m.measures.count) }
            }.padding(24)
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, fr)
        .confirmationDialog("\(kilo(m.doubtful?.kg ?? 0)) kg : c'est bien toi ?", isPresented: Binding(get: { m.doubtful != nil }, set: { if !$0 { m.doubtful = nil } }), presenting: m.doubtful) { d in
            Button("Oui, enregistrer") { m.save(d) }
            Button("Non, ignorer", role: .cancel) { m.doubtful = nil }
        } message: { _ in Text("C'est loin de ta dernière mesure (\(kilo(m.measures.last?.kg ?? 0)) kg).") }
    }

    // MARK: pesée en direct

    private var weighing: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                Circle().fill(m.state == .ready ? Color.green : m.state == .starting ? .orange : .secondary).frame(width: 9, height: 9)
                Text(demo ? "Démonstration" : m.state == .ready ? "Planche connectée" : m.state == .starting ? "Connexion…" : "Planche éteinte")
                Spacer()
                if let b = m.battery { Image(systemName: ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"][b]).help("Piles : \(b) barres sur 4") }
            }.font(.callout).foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(kilo(shown)).font(.system(size: 76, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(m.state == .ready ? .primary : .tertiary).lineLimit(1).minimumScaleFactor(0.6)
                    Text("kg").font(.title2).foregroundStyle(.secondary)
                }
                Text(hint).font(.headline).foregroundStyle(isDone ? Color.green : .primary).fixedSize(horizontal: false, vertical: true)
                ProgressView(value: progress).opacity(progress > 0 && progress < 1 ? 1 : 0)
            }

            plate

            if case .failed(let why) = m.state { note(why) }
            if let t = m.message { note(t) }
            Spacer(minLength: 0)
            if m.state == .ready {
                Button("Remettre à zéro") { m.tare() }.help("À faire planche vide. C'est automatique à la connexion et après chaque pesée.")
            } else if let p = m.pairing {
                HStack(alignment: .top) { ProgressView().controlSize(.small); Text(p).fixedSize(horizontal: false, vertical: true) }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Déjà appairée ? Appuie sur le bouton de façade de la planche.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Appairer la planche") { m.pair() }.controlSize(.large).buttonStyle(.borderedProminent)
                }
            }
        }
    }
    private func note(_ t: String) -> some View { Label(t, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    private var isDone: Bool { if case .done = m.phase { true } else { false } }
    private var shown: Double { if case .done(let k) = m.phase { k } else { abs(m.kg) < 0.25 ? 0 : m.kg } }
    private var progress: Double { if case .settling(let p) = m.phase { p } else { 0 } }
    private var hint: String {
        guard m.state == .ready else { return "En attente de la planche" }
        switch m.phase {
        case .empty: return "Monte sur la planche"
        case .settling: return "Ne bouge plus…"
        case .done: return m.doubtful == nil ? "Mesuré, tu peux descendre" : "À confirmer"
        }
    }

    /// La planche vue de dessus, avec ton centre de gravité.
    private var plate: some View {
        let on = m.kg > 5, sum = max(m.kg, 1), c = m.corners
        let x = on ? (c[0] + c[1] - c[2] - c[3]) / sum : 0, y = on ? (c[0] + c[2] - c[1] - c[3]) / sum : 0
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 22).fill(Color(nsColor: .controlBackgroundColor)).overlay(RoundedRectangle(cornerRadius: 22).stroke(.separator))
                Path { p in p.move(to: CGPoint(x: g.size.width / 2, y: 16)); p.addLine(to: CGPoint(x: g.size.width / 2, y: g.size.height - 16)) }.stroke(.separator, style: StrokeStyle(dash: [4]))
                Circle().fill(on ? Color.accentColor : .clear).frame(width: 22, height: 22)
                    .position(x: g.size.width * (0.5 + 0.45 * min(1, max(-1, x))), y: g.size.height * (0.5 - 0.42 * min(1, max(-1, y))))
            }.frame(height: 150).accessibilityHidden(true)
            HStack {
                Text(on ? "Gauche \(Int((50 - 50 * x).rounded())) %" : "Gauche"); Spacer(); Text(on ? "Droite \(Int((50 + 50 * x).rounded())) %" : "Droite")
            }.font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    // MARK: évolution

    private var visible: [Measure] {
        guard let d = span.days else { return m.measures }
        return m.measures.filter { $0.date > Date().addingTimeInterval(-d * 86400) }
    }

    @ViewBuilder private var history: some View {
        if m.measures.isEmpty {
            ContentUnavailableView("Pas encore de mesure", systemImage: "chart.xyaxis.line", description: Text("Ta courbe commence à la première pesée. Pour comparer, pèse-toi au même moment de la journée.")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Évolution").font(.title2.bold())
                    Spacer()
                    Picker("Période", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                HStack(spacing: 36) {
                    stat("Tendance", kilo(Trend.smooth(m.measures).last!.kg) + " kg", "Moyenne des mesures des 7 derniers jours")
                    stat("Sur 7 jours", Trend.change(m.measures, days: 7).map(signed) ?? "–", "Écart de la tendance")
                    stat("Sur 30 jours", Trend.change(m.measures, days: 30).map(signed) ?? "–", "Écart de la tendance")
                }
                chart.frame(minHeight: 230)
                HStack {
                    Text("Mesures").font(.headline)
                    Spacer()
                    Button("Afficher le fichier") { NSWorkspace.shared.activateFileViewerSelecting([Model.file]) }.help("CSV lisible par Excel ou Numbers")
                }
                List(m.measures.reversed()) { x in
                    HStack {
                        Text(x.date.formatted(.dateTime.weekday(.abbreviated).day().month().year().hour().minute().locale(fr)))
                        Spacer()
                        Text(kilo(x.kg) + " kg").monospacedDigit().fontWeight(.medium)
                        Button { m.remove(x) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary).help("Supprimer cette mesure").accessibilityLabel("Supprimer la mesure de \(kilo(x.kg)) kg")
                    }
                }.listStyle(.inset).frame(minHeight: 120, maxHeight: 210)
            }
        }
    }
    private func stat(_ name: String, _ value: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(name).font(.callout).foregroundStyle(.secondary); Text(value).font(.title2.weight(.semibold)).monospacedDigit() }.help(help)
    }

    private var chart: some View {
        let points = visible, ids = Set(points.map(\.id)), trend = Trend.smooth(m.measures).filter { ids.contains($0.id) }
        let lo = points.map(\.kg).min() ?? 0, hi = points.map(\.kg).max() ?? 1, pad = max(0.8, (hi - lo) * 0.15)
        let near = m.picked.flatMap { p in points.min { abs($0.date.timeIntervalSince(p)) < abs($1.date.timeIntervalSince(p)) } }
        return Chart {
            ForEach(points) { PointMark(x: .value("Date", $0.date), y: .value("kg", $0.kg)).symbolSize(26).foregroundStyle(by: .value("Série", "Mesure")) }
            ForEach(trend) { LineMark(x: .value("Date", $0.date), y: .value("kg", $0.kg)).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5)).foregroundStyle(by: .value("Série", "Tendance sur 7 jours")) }
            if let near {
                RuleMark(x: .value("Date", near.date)).foregroundStyle(.secondary.opacity(0.4))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("\(near.date.formatted(.dateTime.day().month().locale(fr))) : \(kilo(near.kg)) kg").font(.callout).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .chartForegroundStyleScale(["Mesure": Color.secondary.opacity(0.55), "Tendance sur 7 jours": Color.accentColor])
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(kilo(d)) } } } }
        .chartXSelection(value: $m.picked)
        .chartLegend(position: .bottom, alignment: .leading)
    }
}

/// `count` change à chaque mesure et rafraîchit la ligne.
struct GarminRow: View {
    @ObservedObject var g: Garmin
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            switch g.state {
            case .off:
                text("Garmin Connect", "Chaque nouvelle pesée peut y être envoyée automatiquement.")
                Button("Connecter Garmin…") { g.connect() }
            case .connecting:
                ProgressView().controlSize(.small)
                text("Garmin Connect", "Connecte-toi dans la fenêtre de Garmin.")
                Button("Afficher la fenêtre") { g.show() }
            case .sending:
                ProgressView().controlSize(.small)
                text("Garmin Connect", "Envoi en cours…")
            case .idle:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                text("Garmin Connect", "Tes nouvelles pesées sont envoyées automatiquement.")
                if g.older > 0 { Button(g.older == 1 ? "Envoyer la mesure précédente" : "Envoyer les \(g.older) mesures précédentes") { g.sendHistory() } }
                Button("Déconnecter") { g.disconnect() }
            case .login:
                warning
                text("Garmin demande une nouvelle connexion", waiting)
                Button("Se reconnecter…") { g.connect() }
                Button("Déconnecter") { g.disconnect() }
            case .failed(let why):
                warning
                text(why, waiting)
                Button("Voir Garmin") { g.show() }
                if g.ledger.enabled { Button("Réessayer") { g.flush() } } else { Button("Connecter Garmin…") { g.connect() } }
                Button("Déconnecter") { g.disconnect() }
            }
        }
    }
    private var waiting: String { let n = g.pending; return n == 0 ? "Aucune mesure en attente." : n == 1 ? "1 mesure en attente, gardée sur ce Mac." : "\(n) mesures en attente, gardées sur ce Mac." }
    private var warning: some View { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
    private func text(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(title).font(.headline); Text(detail).font(.callout).foregroundStyle(.secondary) }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { if !demo { Pairing.disconnectBoard() } }
    func applicationDidFinishLaunching(_ n: Notification) {
        // BALANCE_CAPTURE=fichier.png : image de la fenêtre après 7 s, pour les essais.
        guard let path = ProcessInfo.processInfo.environment["BALANCE_CAPTURE"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
            guard let v = NSApp.windows.first(where: { $0.isVisible })?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(2) }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            NSApp.terminate(nil)
        }
    }
}

@main struct BalanceApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var model = Model()
    var body: some Scene {
        Window("Balance", id: "main") { ContentView(m: model) }.defaultSize(width: 1040, height: 720)
    }
}
