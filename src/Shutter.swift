// SPDX-License-Identifier: GPL-2.0-or-later
// La fenêtre au repos n'est que l'écran à chiffres. Le survol la déplie, un clic sur l'écran la garde ouverte, le clic suivant la replie.
import SwiftUI

@MainActor final class Shutter: ObservableObject {
    enum Mode { case screen, hover, pinned }
    static let screen = CGSize(width: 480, height: 186), least = CGSize(width: 1012, height: 660), usual = CGSize(width: 1140, height: 760)

    @Published private(set) var mode = Mode.screen
    /// Le reste de la fenêtre est dessiné. Reste vrai pendant le repli.
    @Published private(set) var open = false
    /// Taille du contenu pendant le mouvement : la fenêtre le découvre au lieu de le déformer.
    @Published private(set) var fixed: CGSize?

    /// Vrai quand il ne faut pas replier, par exemple pendant l'appairage.
    var busy = { false }
    /// Remplacés dans les essais.
    var pointer = { NSEvent.mouseLocation }
    var topmost = { (w: NSWindow, p: NSPoint) in NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) == w.windowNumber }
    var pressed = { NSEvent.pressedMouseButtons != 0 }

    private weak var window: NSWindow?
    private let store: UserDefaults?
    private var armed = true, since: TimeInterval?, watch: Timer?
    private var target: NSRect?, turn = 0
    /// Écart entre les coins de la fenêtre dépliée et de l'écran seul, quand le bord du Mac a obligé à la décaler.
    private var shift = CGSize.zero, size: CGSize

    init(store: UserDefaults?) {
        self.store = store
        let s = store?.string(forKey: "ouverte").map(NSSizeFromString) ?? .zero
        size = s.width > 0 ? s : Self.usual
    }

    func attach(_ w: NSWindow) {
        guard window !== w else { return }
        window = w
        w.isRestorable = false; w.setFrameAutosaveName("")
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.styleMask.insert(.fullSizeContentView)
        w.collectionBehavior.insert(.fullScreenNone)
        w.backgroundColor = .windowBackgroundColor
        let v = area(w), saved = store?.string(forKey: "ecran").map(NSPointFromString)
        let corner = saved ?? NSPoint(x: v.midX - Self.usual.width / 2, y: v.midY + Self.usual.height / 2)
        dress(w)
        w.setFrame(fit(corner, Self.screen, screenAt(corner) ?? v), display: true)
    }

    /// Souris entrée ou bougée sur l'écran à chiffres.
    func hovered() {
        guard mode == .screen, armed, let w = window, w.attachedSheet == nil, !pressed() else { since = nil; return }
        look()
    }
    func clicked() {
        guard let w = window, w.attachedSheet == nil else { return }
        switch mode {
        case .screen: mode = .pinned; unfold()
        case .hover: mode = .pinned; look()
        case .pinned: fold()
        }
    }
    func moved() { if mode == .screen { remember() } }

    // MARK: surveillance, seulement quand il y a quelque chose à attendre

    /// Le mode par défaut de la boucle est suspendu pendant un menu ouvert ou un redimensionnement : la fenêtre ne se replie pas sous la main.
    private func look() {
        guard watch == nil else { return }
        since = nil
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .default); watch = t
    }
    private func rest() { watch?.invalidate(); watch = nil; since = nil }
    private func held(_ yes: Bool, _ delay: TimeInterval) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        guard yes else { since = nil; return false }
        if since == nil { since = now }
        return now - since! >= delay
    }
    private func tick() {
        guard let w = window else { return rest() }
        let p = pointer(), inside = (target ?? w.frame).insetBy(dx: -2, dy: -2).contains(p)
        switch mode {
        case .pinned: rest()
        case .screen where !armed: if !inside { armed = true; rest() }
        case .screen:
            if !inside { rest() } else if held(w.attachedSheet == nil && !pressed() && topmost(w, p), 0.12) { mode = .hover; since = nil; unfold() }
        case .hover:
            if held(!inside && w.attachedSheet == nil && !pressed() && !w.isMiniaturized && !busy(), 0.4) { fold() }
        }
    }

    // MARK: mouvements

    private func unfold() {
        guard let w = window else { return }
        let from = target ?? w.frame, v = area(w)
        let to = fit(NSPoint(x: from.minX, y: from.maxY), CGSize(width: min(size.width, v.width), height: min(size.height, v.height)), v)
        shift = CGSize(width: to.minX - from.minX, height: to.maxY - from.maxY)
        open = true; fixed = to.size
        dress(w)
        slide(w, to) { [weak self] in self?.fixed = nil }
        if mode == .hover { look() }
    }
    private func fold() {
        guard let w = window else { return }
        let from = target ?? w.frame
        size = from.size; store?.set(NSStringFromSize(size), forKey: "ouverte")
        mode = .screen; armed = false; fixed = from.size
        dress(w)
        slide(w, fit(NSPoint(x: from.minX - shift.width, y: from.maxY - shift.height), Self.screen, area(w))) { [weak self] in
            self?.open = false; self?.fixed = nil; self?.remember()
        }
        rest(); look()
    }
    private func slide(_ w: NSWindow, _ to: NSRect, then done: @escaping @MainActor () -> Void) {
        turn += 1; target = to
        let mine = turn
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.22
            c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            w.animator().setFrame(to, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.turn == mine else { return }
                self.target = nil; done()
                if w.frame.size != to.size { w.setFrame(to, display: true) }
                self.limits(w)
            }
        })
    }

    private func dress(_ w: NSWindow) {
        let bare = mode == .screen
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = bare }
        if bare { w.styleMask.remove(.resizable) } else { w.styleMask.insert(.resizable) }
        w.minSize = Self.screen
    }
    private func limits(_ w: NSWindow) {
        let v = area(w)
        w.minSize = mode == .screen ? Self.screen : CGSize(width: min(Self.least.width, v.width), height: min(Self.least.height, v.height))
    }
    private func remember() { if let f = window?.frame { store?.set(NSStringFromPoint(NSPoint(x: f.minX, y: f.maxY)), forKey: "ecran") } }
    private func area(_ w: NSWindow) -> NSRect { (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875) }
    private func screenAt(_ corner: NSPoint) -> NSRect? { NSScreen.screens.first { $0.frame.contains(NSPoint(x: corner.x + 40, y: corner.y - 40)) }?.visibleFrame }
    /// Rectangle de coin haut gauche `corner`, ramené dans `v`.
    private func fit(_ corner: NSPoint, _ s: CGSize, _ v: NSRect) -> NSRect {
        NSRect(x: max(v.minX, min(corner.x, v.maxX - s.width)), y: min(v.maxY, max(corner.y, v.minY + s.height)) - s.height, width: s.width, height: s.height)
    }
}

/// Reçoit la souris sur l'écran à chiffres : survol même si une autre app est active, clic, et glisser pour déplacer la fenêtre.
struct Grip: NSViewRepresentable {
    let shutter: Shutter, label: String
    /// Avec une action, le clic la déclenche au lieu d'ouvrir ou de replier : c'est le cas de l'unité.
    var tip: String?, action: (() -> Void)?
    func makeNSView(context: Context) -> Pad { let v = Pad(); v.shutter = shutter; return v }
    func updateNSView(_ v: Pad, context: Context) {
        v.action = action; v.toolTip = tip
        v.setAccessibilityLabel(label)
        v.setAccessibilityHelp(tip ?? (shutter.mode == .pinned ? "Folds the window" : "Keeps the window open"))
    }

    final class Pad: NSView {
        weak var shutter: Shutter?
        var action: (() -> Void)?
        private var start: NSPoint?, origin = NSPoint.zero, dragged = false, monitor: Any?, taken = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            setAccessibilityElement(true); setAccessibilityRole(.button)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { nil }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Après SwiftUI, qui finit de régler la fenêtre dans le même tour de boucle.
            DispatchQueue.main.async { [weak self] in if let self, let w = self.window { self.shutter?.attach(w) } }
        }
        override func resetCursorRects() { if action != nil { addCursorRect(bounds, cursor: .pointingHand) } }

        /// Tout en haut de l'écran, la barre de titre invisible avale un clic sur deux : on le prend avant elle, sauf sur les boutons de fenêtre.
        override func viewWillMove(toWindow w: NSWindow?) {
            super.viewWillMove(toWindow: w)
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard w != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] e in
                MainActor.assumeIsolated { self?.take(e) ?? false } ? nil : e
            }
        }
        private func take(_ e: NSEvent) -> Bool {
            guard let w = window, e.window === w else { return false }
            switch e.type {
            case .leftMouseDown:
                let p = e.locationInWindow
                let onButton = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { w.standardWindowButton($0) }
                    .contains { !$0.isHidden && $0.convert($0.bounds, to: nil).insetBy(dx: -3, dy: -3).contains(p) }
                taken = w.attachedSheet == nil && p.y > w.frame.height - 40 && !onButton && convert(bounds, to: nil).contains(p)
                if taken { w.makeKeyAndOrderFront(nil); mouseDown(with: e) }
                return taken
            case .leftMouseDragged: if taken { mouseDragged(with: e) }; return taken
            default: defer { taken = false }; if taken { mouseUp(with: e) }; return taken
            }
        }
        override func mouseEntered(with e: NSEvent) { shutter?.hovered() }
        override func mouseMoved(with e: NSEvent) { shutter?.hovered() }
        override func mouseDown(with e: NSEvent) { start = shutter?.pointer(); origin = window?.frame.origin ?? .zero; dragged = false }
        override func mouseDragged(with e: NSEvent) {
            guard let s = start, let p = shutter?.pointer() else { return }
            if !dragged, hypot(p.x - s.x, p.y - s.y) < 4 { return }
            dragged = true
            window?.setFrameOrigin(NSPoint(x: origin.x + p.x - s.x, y: origin.y + p.y - s.y))
        }
        override func mouseUp(with e: NSEvent) {
            guard start != nil else { return }
            start = nil
            if dragged { shutter?.moved() } else { press() }
        }
        override func accessibilityPerformPress() -> Bool { press(); return true }
        private func press() { if let action { action() } else { shutter?.clicked() } }
    }
}
