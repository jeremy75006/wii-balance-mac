// SPDX-License-Identifier: GPL-2.0-or-later
// Afficheur à sept segments, comme sur un pèse-personne. Les segments éteints restent à peine visibles.
import SwiftUI

struct Digits: View {
    let value: Double, lit: Bool
    /// Segments a b c d e f g, bit 0 à bit 6.
    static let shapes: [Character: Int] = ["0": 0x3F, "1": 0x06, "2": 0x5B, "3": 0x4F, "4": 0x66, "5": 0x6D, "6": 0x7D, "7": 0x07, "8": 0x7F, "9": 0x6F, "-": 0x40, " ": 0]

    /// Quatre cases, la dernière après la virgule : « 71.5 » donne [" ", "7", "1", "5"].
    static func cells(_ v: Double) -> [Character] {
        let t = Int((abs(v) * 10).rounded())
        guard t <= 9999 else { return ["-", "-", "-", "-"] }
        let s = String(t), body = Array(s.count < 2 ? "0" + s : s)
        let signed = (v < 0 && t > 0 && body.count < 4 ? ["-"] : []) + body
        return Array(repeating: " ", count: 4 - signed.count) + signed
    }

    private static let halo = 18.0
    private static let ink = Color(red: 0.45, green: 0.93, blue: 1)

    var body: some View {
        // La toile déborde pour que le halo ne soit pas coupé.
        Canvas { g, full in
            let size = CGSize(width: full.width - 2 * Self.halo, height: full.height - 2 * Self.halo)
            g.translateBy(x: Self.halo, y: Self.halo)
            let h = size.height, w = h * 0.54, t = h * 0.115, gap = h * 0.15, point = h * 0.1
            var x = size.width - 4 * w - 3 * gap - point - h * 0.09
            g.translateBy(x: h * 0.05, y: 0)
            g.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.07, d: 1, tx: 0, ty: 0))
            func fill(_ p: Path, _ on: Bool) {
                if on, lit { var glow = g; glow.addFilter(.shadow(color: Self.ink.opacity(0.7), radius: 7)); glow.fill(p, with: .color(Self.ink)) }
                else { g.fill(p, with: .color(.white.opacity(0.055))) }
            }
            for (i, c) in Self.cells(value).enumerated() {
                let on = Self.shapes[c] ?? 0
                for s in 0..<7 { fill(Self.segment(s, w, h, t).offsetBy(dx: x, dy: 0), on >> s & 1 == 1) }
                x += w + gap
                if i == 2 { fill(Path(ellipseIn: CGRect(x: x - gap * 0.62, y: h - t * 1.1, width: t * 1.1, height: t * 1.1)), true); x += point }
            }
        }
        .padding(-Self.halo)
        .accessibilityElement().accessibilityLabel("\(kilo(value)) kilogrammes")
    }

    private static func segment(_ s: Int, _ w: Double, _ h: Double, _ t: Double) -> Path {
        let m = h / 2, e = t * 0.09, a = t / 2
        func bar(_ y: Double) -> Path { path([(a + e, y), (t + e, y - a), (w - t - e, y - a), (w - a - e, y), (w - t - e, y + a), (t + e, y + a)]) }
        func post(_ x: Double, _ y0: Double, _ y1: Double) -> Path { path([(x, y0 + e), (x + a, y0 + a + e), (x + a, y1 - a - e), (x, y1 - e), (x - a, y1 - a - e), (x - a, y0 + a + e)]) }
        switch s {
        case 0: return bar(a)
        case 1: return post(w - a, a, m)
        case 2: return post(w - a, m, h - a)
        case 3: return bar(h - a)
        case 4: return post(a, m, h - a)
        case 5: return post(a, a, m)
        default: return bar(m)
        }
    }
    private static func path(_ p: [(Double, Double)]) -> Path { Path { q in q.addLines(p.map { CGPoint(x: $0.0, y: $0.1) }); q.closeSubpath() } }
}
