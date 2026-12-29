// SPDX-License-Identifier: GPL-2.0-or-later
// Liaison avec la planche, vue par macOS comme une manette (IOKit HID).
import CoreBluetooth
import Foundation
import IOKit.hid

final class Board {
    enum State: Equatable { case absent, starting, ready, failed(String) }
    var onState: (State) -> Void = { _ in }
    var onSample: (Sample) -> Void = { _ in }

    /// Une planche est reliée en ce moment.
    private(set) static var linked = false
    private static var asker: CBCentralManager?
    /// macOS demande l'accès au Bluetooth à la première utilisation directe. On la fait dès que la planche est là, pas au moment de quitter.
    static func askAccess() {
        guard asker == nil, CBCentralManager.authorization == .notDetermined else { return }
        asker = CBCentralManager(delegate: nil, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }
    /// Éteint la planche. Sans planche ou sans accès, ne touche pas au Bluetooth.
    static func release() {
        guard linked, CBCentralManager.authorization == .allowedAlways else { return }
        Pairing.disconnectBoard()
    }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var device: IOHIDDevice?
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private var memory: [Int: [UInt8]] = [:]
    private var calibration: Calibration?
    private var attempt = 0

    func start() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x057E, kIOHIDProductIDKey: 0x0306] as CFDictionary)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { c, _, _, d in Unmanaged<Board>.fromOpaque(c!).takeUnretainedValue().attach(d) }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { c, _, _, d in Unmanaged<Board>.fromOpaque(c!).takeUnretainedValue().detach(d) }, me)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let r = IOHIDManagerOpen(manager, 0)
        if r != kIOReturnSuccess { onState(.failed("macOS denied access to game controllers (error 0x\(String(UInt32(bitPattern: r), radix: 16))).")) }
    }

    private func attach(_ d: IOHIDDevice) {
        let name = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? ""
        guard device == nil, !name.contains("RVL-CNT") else { return }       // une manette Wii n'est pas une balance
        Self.linked = true
        device = d; memory = [:]; calibration = nil; attempt = 0
        onState(.starting)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(d, buffer, 64, { c, _, _, _, id, p, n in
            var r = Array(UnsafeBufferPointer(start: p, count: n))
            if r.first != UInt8(truncatingIfNeeded: id) { r.insert(UInt8(truncatingIfNeeded: id), at: 0) }
            Unmanaged<Board>.fromOpaque(c!).takeUnretainedValue().received(r)
        }, me)
        initialise(d)
    }

    private func detach(_ d: IOHIDDevice) {
        guard d == device else { return }
        device = nil; Self.linked = false
        onState(.absent)
    }

    @discardableResult private func send(_ bytes: [UInt8]) -> Bool {
        guard let device else { return false }
        return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(bytes[0]), bytes, bytes.count) == kIOReturnSuccess
    }
    private func write(_ reg: UInt8, _ data: [UInt8]) {
        send([0x16, 0x04, 0xA4, 0x00, reg, UInt8(data.count)] + data + Array(repeating: 0, count: 16 - data.count))
    }
    private func read(_ reg: UInt8, _ n: UInt8) { send([0x17, 0x04, 0xA4, 0x00, reg, 0, n]) }

    /// Réveil de l'extension, lecture du calibrage, puis envoi continu. Recommence si la planche ne répond pas.
    private func initialise(_ d: IOHIDDevice) {
        attempt += 1
        guard attempt <= 5 else { onState(.failed("The board is connected but does not send its calibration. Turn it off, change the batteries if needed, then turn it back on.")); return }
        let steps: [() -> Void] = [
            { self.send([0x11, 0x10]) },                                      // voyant allumé
            { self.write(0xF0, [0x55]) }, { self.write(0xFB, [0x00]) },
            { self.write(0xF1, [0xAA]) }, { self.write(0xF1, [0xAA, 0xAA, 0xAA, 0x55, 0xAA, 0xAA, 0xAA]) },   // réveille les 4 capteurs
            { self.read(0x20, 32) }, { self.read(0x60, 2) },
        ]
        for (i, s) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 + 0.1 * Double(i)) { if self.device == d { s() } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.device == d, self.calibration == nil { self.initialise(d) } }
    }

    private func stream() { send([0x12, 0x04, 0x34]) }

    private func received(_ r: [UInt8]) {
        switch r.first {
        case 0x21 where r.count >= 22:                                        // réponse à une lecture
            guard r[3] & 0x0F == 0 else { return }
            memory[Int(r[4]) << 8 | Int(r[5])] = Array(r[6..<(6 + Int(r[3] >> 4) + 1)])
            guard calibration == nil, let a = memory[0x20], let b = memory[0x30], let t = memory[0x60] else { return }
            calibration = Calibration(block: a + b, tail: t)
            if calibration == nil { memory = [:] } else { stream(); onState(.ready) }
        case 0x20:                                                            // rapport d'état : l'envoi continu s'arrête
            if calibration != nil { stream() }
        case 0x34:
            if let calibration, let s = Sample(report: r, calibration: calibration) { onSample(s) }
        default: break
        }
    }
}
