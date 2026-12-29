// SPDX-License-Identifier: GPL-2.0-or-later
// Dessine l'icône : la planche blanche, son contour gris clair et deux pieds noirs.
// swift icone/icone.swift dossier.iconset && iconutil -c icns dossier.iconset -o icone/Balance.icns
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func gray(_ v: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [v * 0.985, v * 0.992, v, a])! }
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil) }

/// Pied gauche, orteils vers le haut, centré sur (0, 0).
func foot() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 6, y: 78))
    p.addCurve(to: CGPoint(x: 60, y: 22), control1: CGPoint(x: 42, y: 80), control2: CGPoint(x: 62, y: 56))
    p.addCurve(to: CGPoint(x: 36, y: -92), control1: CGPoint(x: 58, y: -16), control2: CGPoint(x: 40, y: -44))
    p.addCurve(to: CGPoint(x: -4, y: -140), control1: CGPoint(x: 34, y: -124), control2: CGPoint(x: 20, y: -140))
    p.addCurve(to: CGPoint(x: -42, y: -92), control1: CGPoint(x: -30, y: -140), control2: CGPoint(x: -43, y: -120))
    p.addCurve(to: CGPoint(x: -56, y: 18), control1: CGPoint(x: -41, y: -48), control2: CGPoint(x: -56, y: -26))
    p.addCurve(to: CGPoint(x: 6, y: 78), control1: CGPoint(x: -56, y: 54), control2: CGPoint(x: -32, y: 76))
    p.closeSubpath()
    for (x, y, r) in [(38.0, 112.0, 25.0), (-4, 113, 17), (-35, 99, 14.5), (-59, 77, 12.5)] { p.addEllipse(in: CGRect(x: x - r, y: y - r * 1.12, width: 2 * r, height: 2.24 * r)) }
    return p
}

func draw(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = Double(px) / 1024
    c.scaleBy(x: k, y: k)
    /// Les ombres ne suivent pas l'échelle : on la donne. Plus marquées en petit, pour rester lisibles.
    let strong = px <= 64 ? 1.7 : px <= 128 ? 1.25 : 1
    func raised(_ p: CGPath, _ top: Double, _ bottom: Double, drop: Double, blur: Double, dark: Double) {
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -drop * k), blur: blur * k, color: gray(0.25, min(0.8, dark * strong))); c.addPath(p); c.setFillColor(gray(bottom)); c.fillPath(); c.restoreGState()
        let b = p.boundingBox
        c.saveGState(); c.addPath(p); c.clip()
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [gray(top), gray(bottom)] as CFArray, locations: [0, 1])!, start: CGPoint(x: 0, y: b.maxY), end: CGPoint(x: 0, y: b.minY), options: [])
        c.restoreGState()
    }
    raised(box(100, 100, 824, 824, 185), 1, 0.94, drop: 10, blur: 22, dark: 0.32)
    raised(box(190, 302, 644, 420, 92), 1, 0.965, drop: 16, blur: 44, dark: 0.42)
    // Contour un peu plus épais en petit, sinon il disparaît.
    let line = px <= 32 ? 40.0 : px <= 64 ? 30 : 20
    c.addPath(box(190 + line / 2, 302 + line / 2, 644 - line, 420 - line, 92 - line / 2)); c.setStrokeColor(gray(px <= 64 ? 0.62 : 0.72)); c.setLineWidth(line); c.strokePath()
    for side in [-1.0, 1] {
        var t = CGAffineTransform(translationX: 512 + side * 142, y: 518).rotated(by: -side * 0.1).scaledBy(x: -side * 1.08, y: 1.08)
        c.addPath(foot().copy(using: &t)!); c.setFillColor(gray(0.07)); c.fillPath()
    }
    return c.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] { for f in [1, 2] {
    try NSBitmapImageRep(cgImage: draw(s * f)).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(s)x\(s)\(f == 2 ? "@2x" : "").png"))
} }
