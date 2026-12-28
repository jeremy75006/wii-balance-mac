// SPDX-License-Identifier: GPL-2.0-or-later
// Fichier FIT « weight » (format public de Garmin) et suivi des mesures déjà envoyées. Calculs purs, sans réseau.
import Foundation

enum Fit {
    static func crc(_ bytes: [UInt8]) -> UInt16 {
        let t: [UInt16] = [0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401, 0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400]
        var c: UInt16 = 0
        for b in bytes { for n in [Int(b & 15), Int(b >> 4)] { c = (c >> 4) ^ t[Int(c & 15)] ^ t[n] } }
        return c
    }

    private static func le<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
    /// Secondes depuis le 31 décembre 1989 UTC.
    private static func time(_ d: Date) -> [UInt8] { le(UInt32(d.timeIntervalSince1970 - 631_065_600)) }
    private static func define(_ local: UInt8, _ message: UInt16, _ fields: [[UInt8]]) -> [UInt8] {
        [0x40 | local, 0, 0] + le(message) + [UInt8(fields.count)] + fields.flatMap { $0 }
    }

    /// Mêmes mesures, même fichier à l'octet près : un renvoi est reconnu comme doublon.
    static func weights(_ m: [Measure]) -> Data {
        var d = define(0, 0, [[0, 1, 0x00], [1, 2, 0x84], [2, 2, 0x84], [3, 4, 0x8C], [4, 4, 0x86]])      // file_id
        d += [0, 9] + le(UInt16(255)) + le(UInt16(1)) + le(UInt32(1)) + time(m.map(\.date).max() ?? Date(timeIntervalSince1970: 631_065_600))
        d += define(1, 30, [[253, 4, 0x86], [0, 2, 0x84]])                                                // weight_scale
        for x in m { d += [1] + time(x.date) + le(UInt16((x.kg * 100).rounded())) }
        var h: [UInt8] = [14, 0x10] + le(UInt16(2132)) + le(UInt32(d.count)) + Array(".FIT".utf8)
        h += le(crc(h))
        return Data(h + d + le(crc(h + d)))
    }
}

/// Ce qui a été envoyé à Garmin. `since` : on n'envoie que les mesures prises après la connexion, sauf demande.
struct Ledger: Codable, Equatable {
    var enabled = false, since = Date.distantFuture, sent: Set<Int> = []

    static func key(_ m: Measure) -> Int { Int(m.date.timeIntervalSince1970) }
    func pending(_ all: [Measure]) -> [Measure] { enabled ? all.filter { $0.date >= since && !sent.contains(Self.key($0)) } : [] }
    func older(_ all: [Measure]) -> [Measure] { all.filter { $0.date < since && !sent.contains(Self.key($0)) } }
}

enum Reply: Equatable {
    case accepted, refused(String)

    /// Réponse du service d'import de Garmin. Un doublon veut dire que la mesure y est déjà.
    init(status: Int, body: String) {
        if status == 409 { self = .accepted; return }
        guard (200..<300).contains(status) else { self = .refused("Garmin a répondu par l'erreur \(status)"); return }
        let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
        let detail = json?["detailedImportResult"] as? [String: Any]
        let failures = detail?["failures"] as? [[String: Any]] ?? []
        let texts = failures.flatMap { ($0["messages"] as? [[String: Any]] ?? [[:]]).map { $0["content"] as? String ?? "raison inconnue" } }
        if let bad = texts.first(where: { !$0.lowercased().contains("duplicate") }) { self = .refused("Garmin a refusé le fichier : \(bad)") } else { self = .accepted }
    }
}
