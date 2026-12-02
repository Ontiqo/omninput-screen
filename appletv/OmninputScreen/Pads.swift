// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import GameController

/// Game controllers as controllers (ODP 1.1), for a computer that takes them (`odp_receiver_controllers_taken`): each
/// connected controller's whole state, up to four, sent on every change (the library repeats it as the protocol asks).
/// While they go as controllers, the system stops turning them into presses (the screen's `controllerUserInteraction`),
/// so a button never also arrives as a key.
final class Pads {
    private let receiver: OpaquePointer
    private var indexOf: [ObjectIdentifier: UInt8] = [:]

    init(receiver: OpaquePointer) {
        self.receiver = receiver
        for c in GCController.controllers() { attach(c) }
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            if let c = n.object as? GCController { self?.attach(c) }
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] n in
            if let c = n.object as? GCController { self?.indexOf[ObjectIdentifier(c)] = nil }
        }
    }

    /// Whether the computer shown takes controllers now.
    var taken: Bool { odp_receiver_controllers_taken(receiver) }

    private func attach(_ c: GCController) {
        guard let pad = c.extendedGamepad, indexOf[ObjectIdentifier(c)] == nil else { return }
        guard let free = (0..<4).map(UInt8.init).first(where: { i in !indexOf.values.contains(i) }) else { return }
        indexOf[ObjectIdentifier(c)] = free
        pad.valueChangedHandler = { [weak self] pad, _ in
            guard let self, self.taken, let index = self.indexOf[ObjectIdentifier(c)] else { return }
            self.send(pad, index)
        }
    }

    private func send(_ p: GCExtendedGamepad, _ index: UInt8) {
        let bits: [(GCControllerButtonInput?, UInt16)] = [
            (p.buttonA, 1), (p.buttonB, 2), (p.buttonX, 4), (p.buttonY, 8),
            (p.leftShoulder, 16), (p.rightShoulder, 32), (p.buttonOptions, 64), (p.buttonMenu, 128),
            (p.leftThumbstickButton, 256), (p.rightThumbstickButton, 512),
            (p.dpad.up, 1024), (p.dpad.down, 2048), (p.dpad.left, 4096), (p.dpad.right, 8192),
            (p.buttonHome, 16384),
        ]
        let buttons = bits.reduce(UInt16(0)) { acc, b in (b.0?.isPressed ?? false) ? acc | b.1 : acc }
        func axis(_ v: Float) -> Int16 { Int16(max(-1, min(1, v)) * 32767) }
        func trigger(_ v: Float) -> UInt8 { UInt8(max(0, min(1, v)) * 255) }
        // GameController's sticks are up positive, as ODP's.
        odp_receiver_pad(receiver, index, buttons, trigger(p.leftTrigger.value), trigger(p.rightTrigger.value),
                         axis(p.leftThumbstick.xAxis.value), axis(p.leftThumbstick.yAxis.value),
                         axis(p.rightThumbstick.xAxis.value), axis(p.rightThumbstick.yAxis.value))
    }
}
