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

/// Wire frames and hold timing for a Caps Lock pulse Linux tty1 will accept.
enum ConsoleCapsLockWire {
    static let xtKeycode: UInt32 = 0x3A
    /// Linux atkbd / QEMU i8042 often ignores a Caps Lock make/break with no hold.
    static let holdNanoseconds: UInt64 = 50_000_000
    /// Let the VNC handshake and the -258 acknowledgement settle before the connect reset.
    static let autoResetDelayNanoseconds: UInt64 = 150_000_000
    /// If the LED still reports Caps Lock on, retry once with the other key encoding.
    static let retryDelayNanoseconds: UInt64 = 350_000_000

    static func frame(down: Bool, extended: Bool) -> Data {
        if extended {
            return RFBQEMUExtendedKeyEvent.packet(
                keysym: ConsoleKeyboardSession.capsLock,
                down: down,
                xtKeycode: xtKeycode
            )
        }
        return RFBKeyEvent.packet(keysym: ConsoleKeyboardSession.capsLock, down: down)
    }

    static func shiftReleaseFrame(extended: Bool) -> Data {
        if extended {
            return RFBQEMUExtendedKeyEvent.packet(
                keysym: ConsoleKeyboardSession.shiftL,
                down: false,
                xtKeycode: 0x2A
            )
        }
        return RFBKeyEvent.packet(keysym: ConsoleKeyboardSession.shiftL, down: false)
    }
}

/// Sends Caps Lock down and up as separate frames, holding the key between them.
enum ConsoleCapsLockPulseRunner {
    static func send(
        extended: Bool,
        releaseShift: Bool,
        holdNanoseconds: UInt64 = ConsoleCapsLockWire.holdNanoseconds,
        send: (Data) -> Void
    ) async -> UInt64 {
        if releaseShift {
            send(ConsoleCapsLockWire.shiftReleaseFrame(extended: extended))
        }
        send(ConsoleCapsLockWire.frame(down: true, extended: extended))
        let started = DispatchTime.now().uptimeNanoseconds
        try? await Task.sleep(nanoseconds: holdNanoseconds)
        let held = DispatchTime.now().uptimeNanoseconds &- started
        send(ConsoleCapsLockWire.frame(down: false, extended: extended))
        return held
    }
}

/// Tracks QEMU LED state for one VNC connection and resets guest Caps Lock once.
struct ConsoleCapsLockController: Equatable {
    private(set) var remoteCapsLock: Bool?
    private(set) var sawInitialLED = false
    private(set) var didAutoReset = false
    private(set) var didFallbackRetry = false

    var indicatorOn: Bool { remoteCapsLock == true }
    var usesStatelessToggle: Bool { remoteCapsLock == nil }

    mutating func beginConnection() {
        remoteCapsLock = nil
        sawInitialLED = false
        didAutoReset = false
        didFallbackRetry = false
    }

    /// Only the first LED report on a connection can schedule the connect reset.
    /// The caller waits, sends a held pulse, and retries once if Caps Lock stays on.
    mutating func handleLED(_ state: QEMULedState) -> Bool {
        remoteCapsLock = state.capsLockOn
        guard !sawInitialLED else { return false }
        sawInitialLED = true
        guard state.capsLockOn, !didAutoReset else { return false }
        didAutoReset = true
        return true
    }

    /// One fallback pulse, and only while the LED still reports Caps Lock on.
    mutating func beginFallbackRetry() -> Bool {
        guard remoteCapsLock == true, didAutoReset, !didFallbackRetry else { return false }
        didFallbackRetry = true
        return true
    }
}
