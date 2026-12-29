// SPDX-License-Identifier: GPL-2.0-or-later
// Déplie et replie une vraie fenêtre avec une fausse souris : la tienne ne bouge pas.
import SwiftUI

struct Probe: View {
    @ObservedObject var s: Shutter
    var body: some View { Color.black.overlay { Grip(shutter: s, label: "essai") }.overlay(alignment: .bottomTrailing) { Grip(shutter: s, label: "unité", tip: "t") { Essai.units += 1 }.frame(width: 66, height: 72) }.frame(width: 480, height: 186).frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading).ignoresSafeArea() }
}

@main @MainActor struct Essai {
    static var mouse = NSPoint(x: -5000, y: -5000), failures = 0, units = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "ÉCHEC ", what); if !ok { failures += 1 } }
    static func wait(_ t: Double) { let end = Date() + t; while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: min(end, Date() + 0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } } }
    static func near(_ a: NSRect, _ b: NSRect) -> Bool { abs(a.minX - b.minX) < 1.5 && abs(a.maxY - b.maxY) < 1.5 && abs(a.width - b.width) < 1.5 && abs(a.height - b.height) < 1.5 }

    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory); NSApp.finishLaunching()
        let name = "essai-\(UUID())", store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let s = Shutter(store: store); var busy = false
        s.pointer = { mouse }; s.topmost = { _, _ in true }; s.pressed = { false }; s.busy = { busy }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.alphaValue = 0.02; w.contentView = NSHostingView(rootView: Probe(s: s)); w.orderFront(nil); wait(0.4)
        func event(_ t: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: t, location: w.convertPoint(fromScreen: mouse), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        func click() { NSApp.postEvent(event(.leftMouseDown), atStart: false); NSApp.postEvent(event(.leftMouseUp), atStart: false); wait(0.05) }
        func over(_ f: NSRect) { mouse = NSPoint(x: f.minX + 240, y: f.maxY - 93); s.hovered() }
        let away = { mouse = NSPoint(x: -5000, y: -5000) }
        let v = w.screen!.visibleFrame, home = w.frame

        check(w.frame.size == Shutter.screen && s.mode == .screen && !s.open, "au départ : l'écran seul")
        check(w.standardWindowButton(.closeButton)!.isHidden && !w.styleMask.contains(.resizable), "ni boutons ni redimensionnement")
        over(home); wait(0.05); away(); wait(0.4)
        check(near(w.frame, home) && s.mode == .screen, "simple passage : rien ne s'ouvre")
        over(home); wait(0.7)
        check(s.mode == .hover && s.open && w.frame.width > 1000 && v.insetBy(dx: -1, dy: -1).contains(w.frame), "survol : la fenêtre s'étend, dans les limites du Mac")
        check(!w.standardWindowButton(.closeButton)!.isHidden, "les boutons de fenêtre reviennent")
        mouse = NSPoint(x: w.frame.maxX - 20, y: w.frame.minY + 20); wait(0.8)
        check(s.mode == .hover, "souris ailleurs dans la fenêtre : elle reste ouverte")
        busy = true; away(); wait(0.8); check(s.mode == .hover, "appairage en cours : elle reste ouverte")
        busy = false; wait(1); check(s.mode == .screen && !s.open && near(w.frame, home), "souris partie : écran seul, à la même place")

        over(home); wait(0.7); over(w.frame); click(); away(); wait(1)
        check(s.mode == .pinned && s.open && w.frame.width > 1000, "clic sur l'écran : reste ouverte sans la souris")
        over(w.frame); click(); wait(0.8)
        check(s.mode == .screen && !s.open && near(w.frame, home), "clic suivant : écran seul, même avec la souris dessus")
        s.hovered(); wait(0.5); check(s.mode == .screen, "elle ne se rouvre pas tant que la souris n'est pas partie")
        away(); wait(0.3); over(home); wait(0.7); check(s.mode == .hover, "puis le survol marche à nouveau")
        over(w.frame); click(); click(); click(); wait(0.7); check(s.mode == .pinned && w.frame.width > 1000, "clics rapides : état cohérent")
        click(); away(); wait(0.8); check(near(w.frame, home) && !s.open, "et retour exact")

        mouse = NSPoint(x: home.minX + 450, y: home.minY + 40); click(); wait(0.3); check(units == 1 && s.mode == .screen, "clic sur l'unité : change l'unité, sans ouvrir")
        away(); wait(0.2)

        // Coin en bas à droite : la fenêtre se décale, puis l'écran revient à sa place.
        let corner = NSRect(x: v.maxX - 480, y: v.minY, width: 480, height: 186)
        w.setFrame(corner, display: true); over(corner); wait(0.7)
        check(s.mode == .hover && v.insetBy(dx: -1, dy: -1).contains(w.frame), "au bord du Mac : tout reste visible")
        away(); wait(1); check(near(w.frame, corner), "et l'écran revient dans son coin")

        // Glisser l'écran déplace la fenêtre sans compter comme un clic.
        w.setFrame(home, display: true); mouse = NSPoint(x: home.minX + 240, y: home.maxY - 93)
        NSApp.postEvent(event(.leftMouseDown), atStart: false); wait(0.05); mouse.x += 60; mouse.y -= 30; NSApp.postEvent(event(.leftMouseDragged), atStart: false); NSApp.postEvent(event(.leftMouseUp), atStart: false); wait(0.05); away(); wait(0.3)
        check(s.mode == .screen && near(w.frame, home.offsetBy(dx: 60, dy: -30)), "glisser déplace, sans ouvrir")
        // Le haut de l'écran est sous la barre de titre invisible : le clic doit passer quand même.
        mouse = NSPoint(x: w.frame.minX + 240, y: w.frame.maxY - 8); click(); wait(0.5); check(s.mode == .pinned, "clic tout en haut de l'écran")
        for n in 1...6 { mouse = NSPoint(x: w.frame.minX + 100 + Double(n) * 50, y: w.frame.maxY - Double(3 + 4 * n)); click(); wait(0.4); check((s.mode == .pinned) == (n % 2 == 0), "encore en haut, clic \(n)") }
        let b = w.standardWindowButton(.closeButton)!, root = w.contentView!.superview!
        check(root.hitTest(b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: root.superview)) is NSButton, "le bouton de fermeture reste cliquable")
        click(); away(); wait(0.8)
        let again = Shutter(store: store), w2 = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w2.isReleasedWhenClosed = false; again.attach(w2); check(near(w2.frame, w.frame), "la place est retenue au prochain lancement")
        print(failures == 0 ? "Fenêtre : tout est bon." : "\(failures) échec(s)")
        store.removePersistentDomain(forName: name); exit(failures == 0 ? 0 : 1)
    }
}
