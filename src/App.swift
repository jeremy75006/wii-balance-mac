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

    /// En démonstration, le suivi est dans un dossier vide et les boutons sont coupés : rien ne part.
    private(set) var hub: Hub!

    private let board = Board()
    private var weigher = Weigher(), store: Store?, pairer: Pairing?
    private var lastShown = 0.0, lastUse = ProcessInfo.processInfo.systemUptime, idle: Timer?

    static let file: URL = demo
        ? FileManager.default.temporaryDirectory.appendingPathComponent("balance-demo.csv")
        : URL.applicationSupportDirectory.appendingPathComponent("Balance/mesures.csv")

    init() {
        if demo { try? FileManager.default.removeItem(at: Self.file) }
        do { store = try Store(file: Self.file) } catch { message = "\(error.localizedDescription). Fix the file, then reopen Balance: nothing will be saved until then." }
        if demo { fillDemo() }
        measures = store?.all ?? []
        let folder = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("balance-demo-\(UUID())") : Self.file.deletingLastPathComponent()
        hub = Hub(folder: folder) { [weak self] in self?.measures ?? [] }
        if demo { runDemo(); return }
        hub.flush()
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
        do { try store.add(m); measures = store.all; justSaved = m; hub.flush() } catch { message = "Measurement not saved: \(error.localizedDescription)" }
    }
    func remove(_ m: Measure) {
        do { try store?.remove(m); measures = store?.all ?? []; if justSaved == m { justSaved = nil } } catch { message = "Could not delete: \(error.localizedDescription)" }
    }
    func tare() { weigher.requestTare() }

    func pair() {
        message = nil; pairing = "Now press the red SYNC button, under the battery cover."
        let p = Pairing(); pairer = p
        p.start(status: { [weak self] s in if s.hasPrefix("Searching") == false { self?.pairing = s } }, done: { [weak self] error in
            guard let self else { return }
            pairer = nil
            if let error { pairing = nil; message = error; return }
            pairing = "Connecting to the board…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                guard self.pairing != nil, self.state == .absent else { return }
                self.pairing = nil
                self.message = "The board is paired but did not connect. Press its front button."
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

let english = Locale(identifier: "en_GB")

enum Span: String, CaseIterable, Identifiable {
    case month = "1 month", quarter = "3 months", year = "1 year", all = "All"
    var id: Self { self }
    var days: Double? { switch self { case .month: 30; case .quarter: 91; case .year: 365; case .all: nil } }
}

struct ContentView: View {
    @ObservedObject var m: Model
    @AppStorage("span") private var span = Span.quarter
    @AppStorage("unit") private var unit = Unit.kg
    @ObservedObject var shutter: Shutter

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                readout.frame(width: Shutter.screen.width, height: Shutter.screen.height)
                if shutter.open { weighing.padding(24).background(Color(nsColor: .underPageBackgroundColor).opacity(0.5)) }
            }.frame(width: Shutter.screen.width)
            if shutter.open {
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    history.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Divider()
                    ServicesRow(hub: m.hub, count: m.measures.count)
                }.padding(24)
            }
        }
        .frame(width: shutter.fixed?.width, height: shutter.fixed?.height, alignment: .topLeading)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, english)
        .confirmationDialog("\(unit.text(m.doubtful?.kg ?? 0)): is that you?", isPresented: Binding(get: { m.doubtful != nil }, set: { if !$0 { m.doubtful = nil } }), presenting: m.doubtful) { d in
            Button("Yes, save") { m.save(d) }
            Button("No, ignore", role: .cancel) { m.doubtful = nil }
        } message: { _ in Text("This is far from your last measurement (\(unit.text(m.measures.last?.kg ?? 0))).") }
    }

    // MARK: pesée en direct

    private var weighing: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                Circle().fill(m.state == .ready ? Color.green : m.state == .starting ? .orange : .secondary).frame(width: 9, height: 9)
                Text(demo ? "Demo" : m.state == .ready ? "Board connected" : m.state == .starting ? "Connecting…" : "Board off")
                Spacer()
                if let b = m.battery { Image(systemName: ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"][b]).help("Batteries: \(b) of 4 bars") }
            }.font(.callout).foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(hint).font(.headline).foregroundStyle(isDone ? Color.green : .primary).fixedSize(horizontal: false, vertical: true)
                ProgressView(value: progress).opacity(progress > 0 && progress < 1 ? 1 : 0)
            }

            plate

            if case .failed(let why) = m.state { note(why) }
            if let t = m.message { note(t) }
            Spacer(minLength: 0)
            if m.state == .ready {
                Button("Reset to zero") { m.tare() }.help("Do this with nobody on the board. It is automatic on connection and after each weighing.")
            } else if let p = m.pairing {
                HStack(alignment: .top) { ProgressView().controlSize(.small); Text(p).fixedSize(horizontal: false, vertical: true) }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Already paired? Press the button on the front of the board.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Pair the board") { m.pair() }.controlSize(.large).buttonStyle(.borderedProminent)
                }
            }
        }
    }
    /// L'écran à chiffres, seul visible au repos. Une alerte y reste signalée, le détail est dans la fenêtre dépliée.
    private var readout: some View {
        HStack(alignment: .bottom, spacing: 12) {
            Digits(value: unit.value(shown), lit: m.state == .ready).frame(height: 126)
            Text(unit.rawValue).font(.system(size: 22, weight: .medium)).frame(width: 28, alignment: .leading).foregroundStyle(.white.opacity(m.state == .ready ? 0.75 : 0.3))
        }
        .padding(.horizontal, 26).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.05, green: 0.08, blue: 0.11))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                if alert { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                if shutter.mode == .pinned { Image(systemName: "pin.fill").foregroundStyle(.white.opacity(0.45)) }
            }.font(.system(size: 12)).padding(10)
        }
        .overlay { Grip(shutter: shutter, label: "\(unit.number(shown)) \(unit.spoken)") }
        .overlay(alignment: .bottomTrailing) {
            Grip(shutter: shutter, label: "Unit: \(unit.spoken)", tip: "Switch to \(unit.other.spoken)") { unit = unit.other }.frame(width: 66, height: 72)
        }
    }
    private var alert: Bool { if case .failed = m.state { true } else { m.message != nil } }
    private func note(_ t: String) -> some View { Label(t, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    private var isDone: Bool { if case .done = m.phase { true } else { false } }
    private var shown: Double { if case .done(let k) = m.phase { k } else { abs(m.kg) < 0.25 ? 0 : m.kg } }
    private var progress: Double { if case .settling(let p) = m.phase { p } else { 0 } }
    private var hint: String {
        guard m.state == .ready else { return "Waiting for the board" }
        switch m.phase {
        case .empty: return "Step on the board"
        case .settling: return "Stand still…"
        case .done: return m.doubtful == nil ? "Done, you can step off" : "To be confirmed"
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
                Text(on ? "Left \(Int((50 - 50 * x).rounded()))%" : "Left"); Spacer(); Text(on ? "Right \(Int((50 + 50 * x).rounded()))%" : "Right")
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
            ContentUnavailableView("No measurements yet", systemImage: "chart.xyaxis.line", description: Text("Your chart starts with your first weighing. To compare, weigh yourself at the same time of day.")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("History").font(.title2.bold())
                    Spacer()
                    Picker("Period", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                HStack(spacing: 36) {
                    stat("Trend", unit.text(Trend.smooth(m.measures).last!.kg), "Average of the last 7 days")
                    stat("Over 7 days", Trend.change(m.measures, days: 7).map(unit.change) ?? "–", "Change in the trend")
                    stat("Over 30 days", Trend.change(m.measures, days: 30).map(unit.change) ?? "–", "Change in the trend")
                }
                chart.frame(minHeight: 140)
                HStack {
                    Text("Measurements").font(.headline)
                    Spacer()
                    Button("Show file") { NSWorkspace.shared.activateFileViewerSelecting([Model.file]) }.help("CSV file for Excel or Numbers, always in kg")
                }
                List(m.measures.reversed()) { x in
                    HStack {
                        Text(x.date.formatted(.dateTime.weekday(.abbreviated).day().month().year().hour().minute().locale(english)))
                        Spacer()
                        Text(unit.text(x.kg)).monospacedDigit().fontWeight(.medium)
                        Button { m.remove(x) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary).help("Delete this measurement").accessibilityLabel("Delete the \(unit.text(x.kg)) measurement")
                    }
                }.listStyle(.inset).frame(minHeight: 110, maxHeight: 190)
            }
        }
    }
    private func stat(_ name: String, _ value: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(name).font(.callout).foregroundStyle(.secondary); Text(value).font(.title2.weight(.semibold)).monospacedDigit() }.help(help)
    }

    private var chart: some View {
        let points = visible, ids = Set(points.map(\.id)), trend = Trend.smooth(m.measures).filter { ids.contains($0.id) }
        let values = points.map { unit.value($0.kg) }, lo = values.min() ?? 0, hi = values.max() ?? 1, pad = max(unit.value(0.8), (hi - lo) * 0.15)
        let near = m.picked.flatMap { p in points.min { abs($0.date.timeIntervalSince(p)) < abs($1.date.timeIntervalSince(p)) } }
        return Chart {
            ForEach(points) { PointMark(x: .value("Date", $0.date), y: .value("Weight", unit.value($0.kg))).symbolSize(26).foregroundStyle(by: .value("Series", "Measurement")) }
            ForEach(trend) { LineMark(x: .value("Date", $0.date), y: .value("Weight", unit.value($0.kg))).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5)).foregroundStyle(by: .value("Series", "7-day trend")) }
            if let near {
                RuleMark(x: .value("Date", near.date)).foregroundStyle(.secondary.opacity(0.4))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("\(near.date.formatted(.dateTime.day().month().locale(english))): \(unit.text(near.kg))").font(.callout).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .chartForegroundStyleScale(["Measurement": Color.secondary.opacity(0.55), "7-day trend": Color.accentColor])
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(d.formatted(.number.precision(.fractionLength(1)).locale(english))) } } } }
        .chartXSelection(value: $m.picked)
        .chartLegend(position: .bottom, alignment: .leading)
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
    @StateObject private var shutter = Shutter(store: demo ? nil : .standard)
    var body: some Scene {
        Window("Balance", id: "main") {
            ContentView(m: model, shutter: shutter).onAppear {
                shutter.busy = { [weak model] in model?.pairing != nil }
                // BALANCE_CLICS=1 : autant de clics sur l'écran au départ, pour les images et les essais.
                for i in 0..<(Int(ProcessInfo.processInfo.environment["BALANCE_CLICS"] ?? "") ?? 0) { DispatchQueue.main.asyncAfter(deadline: .now() + 1 + 1.5 * Double(i)) { shutter.clicked() } }
            }
        }
        .windowStyle(.hiddenTitleBar).windowResizability(.contentMinSize).defaultSize(Shutter.screen)
    }
}
