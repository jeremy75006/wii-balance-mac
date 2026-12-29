// SPDX-License-Identifier: GPL-2.0-or-later
// Socle commun aux connexions : état affiché et suivi, sur disque, de ce qui a été envoyé.
import Combine
import Foundation

enum LinkState: Equatable { case off, connecting, idle, sending, login, failed(String) }

@MainActor class Link: NSObject, ObservableObject {
    @Published var state = LinkState.off
    @Published private(set) var ledger = Ledger()
    let service: Service, file: URL
    let measures: () -> [Measure]
    private var retry: Timer?

    init(_ service: Service, file: URL, measures: @escaping () -> [Measure]) {
        self.service = service; self.file = file; self.measures = measures
        super.init()
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                ledger = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file))
                state = ledger.enabled ? .idle : .off
            } catch { state = .failed("The sending record cannot be read (\(file.lastPathComponent)). Reconnect \(service.name).") }
        }
        retry = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, case .failed = self.state { self.flush() } }
        }
    }

    var pending: Int { ledger.pending(measures()).count }
    var older: Int { service.currentOnly ? 0 : ledger.older(measures()).count }

    func change(_ edit: (inout Ledger) -> Void) throws {
        var l = ledger; edit(&l)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(l).write(to: file, options: .atomic)
        ledger = l
    }
    func enable() throws { try change { if !$0.enabled { $0.enabled = true; $0.since = min($0.since, Date()) } } }

    func sendHistory() {
        do { try change { $0.since = .distantPast }; flush() } catch { state = .failed(error.localizedDescription) }
    }
    func flush() {}
    func disconnect() {}
}
