import Foundation

enum RFBSetEncodings {
    static let messageType: UInt8 = 2
    /// QEMU Extended Key Event. Signed value -258, transmitted as 0xFFFFFEFE.
    static let qemuExtendedKeyEvent: Int32 = -258
    /// QEMU LED State. Signed value -261, transmitted as 0xFFFFFEFB.
    static let qemuLedState: Int32 = -261

    /// Encodings DreamCompute requires the VNC client to advertise.
    static let requiredPseudoEncodings: [Int32] = [qemuExtendedKeyEvent, qemuLedState]

    static func packet(encodings: [Int32]) -> Data {
        var data = Data([messageType, 0])
        var count = UInt16(encodings.count).bigEndian
        withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
        for encoding in encodings {
            var value = UInt32(bitPattern: encoding).bigEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        return data
    }
}

struct QEMULedState: Equatable {
    var raw: UInt8

    static let scrollLockMask: UInt8 = 0x01
    static let numLockMask: UInt8 = 0x02
    static let capsLockMask: UInt8 = 0x04

    var scrollLockOn: Bool { raw & Self.scrollLockMask != 0 }
    var numLockOn: Bool { raw & Self.numLockMask != 0 }
    var capsLockOn: Bool { raw & Self.capsLockMask != 0 }
}

enum ConsoleKeyboardSession {
    static let capsLock: UInt32 = 0xFFE5
    static let shiftL: UInt32 = 0xFFE1
    static let shiftR: UInt32 = 0xFFE2
    static let controlL: UInt32 = 0xFFE3
    static let altL: UInt32 = 0xFFE9
    static let superL: UInt32 = 0xFFEB

    static let modifierReleaseOrder: [UInt32] = [shiftL, shiftR, controlL, altL, superL]

    static func capsLockPulse() -> [RFBKeyStroke] {
        RFBKeyEvent.tap(capsLock)
    }

    static func modifierReleaseStrokes() -> [RFBKeyStroke] {
        modifierReleaseOrder.map { RFBKeyStroke(keysym: $0, down: false) }
    }
}

/// Tracks QEMU LED state for one VNC connection and resets guest Caps Lock once.
struct ConsoleCapsLockController: Equatable {
    private(set) var remoteCapsLock: Bool?
    private(set) var sawInitialLED = false
    private(set) var didAutoReset = false

    var indicatorOn: Bool { remoteCapsLock == true }
    var usesStatelessToggle: Bool { remoteCapsLock == nil }

    mutating func beginConnection() {
        remoteCapsLock = nil
        sawInitialLED = false
        didAutoReset = false
    }

    /// Returns the Caps Lock pulse to send. Only the first LED report on a connection can auto-reset.
    mutating func handleLED(_ state: QEMULedState) -> [RFBKeyStroke] {
        remoteCapsLock = state.capsLockOn
        guard !sawInitialLED else { return [] }
        sawInitialLED = true
        guard state.capsLockOn, !didAutoReset else { return [] }
        didAutoReset = true
        return ConsoleKeyboardSession.capsLockPulse()
    }
}
