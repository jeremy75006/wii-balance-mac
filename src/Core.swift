// SPDX-License-Identifier: GPL-2.0-or-later
// Calculs purs : décodage de la planche, détection d'une pesée stable, enregistrement. Aucun accès au Bluetooth.
import Foundation

/// Ordre des capteurs dans les données : haut droite, bas droite, haut gauche, bas gauche.
struct Calibration: Equatable {
    var zero: [Double], kg17: [Double], kg34: [Double], refTemp: Double

    /// `block` = 32 octets lus en 0xA40020, `tail` = 2 octets lus en 0xA40060.
    init?(block: [UInt8], tail: [UInt8]) {
        guard block.count == 32, tail.count >= 2 else { return nil }
        let w = stride(from: 4, to: 28, by: 2).map { Double(Int(block[$0]) << 8 | Int(block[$0 + 1])) }
        zero = Array(w[0..<4]); kg17 = Array(w[4..<8]); kg34 = Array(w[8..<12]); refTemp = Double(tail[0])
        let sum = block[28..<32].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard Self.crc(Array(block[4..<28]) + block[0..<2] + tail[0..<2]) == sum,
              (0..<4).allSatisfy({ zero[$0] < kg17[$0] && kg17[$0] < kg34[$0] }) else { return nil }
    }

    static func crc(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            c ^= UInt32(b)
            for _ in 0..<8 { c = c & 1 == 1 ? c >> 1 ^ 0xEDB8_8320 : c >> 1 }
        }
        return ~c
    }

    func kg(_ i: Int, _ raw: Double) -> Double {
        raw < kg17[i] ? 17 * (raw - zero[i]) / (kg17[i] - zero[i])
                      : 17 + 17 * (raw - kg17[i]) / (kg34[i] - kg17[i])
    }
}

struct Sample {
    var kg: [Double]            // haut droite, bas droite, haut gauche, bas gauche
    var battery: Int            // 0...4 barres
    var button: Bool
    var total: Double { kg.reduce(0, +) }

    /// Rapport 0x34 : identifiant, 2 octets de boutons, 19 octets d'extension.
    init?(report r: [UInt8], calibration c: Calibration) {
        guard r.count >= 14, r[0] == 0x34 else { return nil }
        let e = Array(r[3...])
        guard e[0..<8].contains(where: { $0 != 0xFF }), e[0..<8].contains(where: { $0 != 0 }) else { return nil }
        // Correction de température de Wii Fit.
        let k = 0.99908 * (1 - 0.0007 * (Double(e[8]) - c.refTemp))
        kg = (0..<4).map { c.kg($0, Double(Int(e[2 * $0]) << 8 | Int(e[2 * $0 + 1]))) * k }
        battery = e[10] >= 0x82 ? 4 : e[10] >= 0x7D ? 3 : e[10] >= 0x78 ? 2 : e[10] >= 0x6A ? 1 : 0
        button = r[2] & 0x08 != 0
    }

    init(kg: [Double], battery: Int = 4, button: Bool = false) { self.kg = kg; self.battery = battery; self.button = button }
}

/// Transforme le flux de mesures en pesées : zéro à vide, puis moyenne dès que le poids est stable.
struct Weigher {
    enum Phase: Equatable { case empty, settling(Double), done(Double) }
    static let window = 3.0, spread = 0.8, minimum = 10.0
    private(set) var phase = Phase.empty
    private(set) var tare = [0.0, 0, 0, 0]
    private(set) var needsTare = true
    private(set) var net = [0.0, 0, 0, 0]
    private var recent: [(t: Double, kg: [Double])] = []
    var total: Double { net.reduce(0, +) }

    mutating func requestTare() { needsTare = true; recent = [] }

    /// Renvoie un poids une seule fois par montée sur la planche.
    mutating func add(_ s: Sample, at t: Double) -> Double? {
        recent.append((t, s.kg))
        recent.removeAll { $0.t < t - Self.window }
        net = zip(s.kg, tare).map(-)
        let sums = recent.map { zip($0.kg, tare).map(-).reduce(0, +) }
        let long = t - recent[0].t

        if total < 5 {
            phase = .empty
            // Zéro automatique : à vide, stable, une fois par connexion et après chaque descente.
            if needsTare, long > 1, let hi = sums.max(), let lo = sums.min(), hi - lo < 0.3, abs(s.total) < 4 {
                tare = (0..<4).map { i in recent.map { $0.kg[i] }.reduce(0, +) / Double(recent.count) }
                net = zip(s.kg, tare).map(-)
                needsTare = false
            }
            return nil
        }
        if case .done = phase { return nil }
        guard total >= Self.minimum else { return nil }
        needsTare = true
        guard long > Self.window * 0.93, recent.count >= 20, let hi = sums.max(), let lo = sums.min(), hi - lo < Self.spread else {
            phase = .settling(lo(sums) ? min(1, long / Self.window) : 0)
            return nil
        }
        let sorted = sums.sorted(), cut = sorted.count / 10
        let kept = sorted[cut..<(sorted.count - cut)]
        let kg = kept.reduce(0, +) / Double(kept.count)
        phase = .done(kg)
        return kg
    }

    private func lo(_ sums: [Double]) -> Bool { (sums.max() ?? 0) - (sums.min() ?? 0) < Self.spread }
}

struct Measure: Identifiable, Equatable {
    var date: Date, kg: Double
    var id: Date { date }
}

/// Unité affichée. Les mesures sont toujours gardées et envoyées en kg.
enum Unit: String {
    case kg, lb
    var other: Unit { self == .kg ? .lb : .kg }
    var spoken: String { self == .kg ? "kilograms" : "pounds" }
    func value(_ kg: Double) -> Double { self == .kg ? kg : kg / 0.45359237 }
    func number(_ kg: Double) -> String { value(kg).formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(Locale(identifier: "en_US"))) }
    func text(_ kg: Double) -> String { number(kg) + " " + rawValue }
    /// Écart avec son signe.
    func change(_ kg: Double) -> String { let v = value(kg); return (abs(v) < 0.05 ? "" : v > 0 ? "+" : "−") + text(abs(kg)) }
}

/// Fichier CSV lisible par Excel ou Numbers : date ISO ; poids en kg.
final class Store {
    let file: URL
    private(set) var all: [Measure] = []
    private static let header = "date;poids_kg"

    init(file: URL) throws {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let iso = ISO8601DateFormatter()
        let lines = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline)
        for (n, l) in lines.enumerated() {
            let c = l.split(separator: ";").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\u{FEFF}")) }
            if n == 0, c.first == "date" { continue }
            guard c.count >= 2, let d = iso.date(from: c[0]), let kg = Double(c[1].replacingOccurrences(of: ",", with: ".")) else {
                throw NSError(domain: "Balance", code: 1, userInfo: [NSLocalizedDescriptionKey: "Line \(n + 1) of \(file.lastPathComponent) cannot be read"])
            }
            all.append(Measure(date: d, kg: kg))
        }
        all.sort { $0.date < $1.date }
    }

    func add(_ m: Measure) throws { try save((all + [m]).sorted { $0.date < $1.date }) }
    func remove(_ m: Measure) throws { try save(all.filter { $0.id != m.id }) }

    private func save(_ list: [Measure]) throws {
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        let text = ([Self.header] + list.map { "\(iso.string(from: $0.date));\(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0.kg))" })
            .joined(separator: "\n") + "\n"
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        all = list
    }
}

enum Trend {
    /// Moyenne des mesures des 7 jours précédant chaque mesure : gomme les variations d'eau et de repas.
    static func smooth(_ m: [Measure], days: Double = 7) -> [Measure] {
        m.map { p in
            let w = m.filter { $0.date <= p.date && $0.date > p.date.addingTimeInterval(-days * 86400) }
            return Measure(date: p.date, kg: w.map(\.kg).reduce(0, +) / Double(w.count))
        }
    }

    /// Écart de la tendance entre maintenant et `days` jours plus tôt ; nil sans mesure assez ancienne.
    static func change(_ m: [Measure], days: Double) -> Double? {
        let s = smooth(m)
        guard let last = s.last, let then = s.last(where: { $0.date <= last.date.addingTimeInterval(-days * 86400) }),
              then.date > last.date.addingTimeInterval(-days * 86400 * 1.5 - 3 * 86400) else { return nil }
        return last.kg - then.kg
    }
}
