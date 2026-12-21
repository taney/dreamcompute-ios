import Foundation

enum RFBPointerEvent {
    static let messageType: UInt8 = 5
    static let wheelUpMask: UInt8 = 0x08
    static let wheelDownMask: UInt8 = 0x10

    static func packet(x: UInt16, y: UInt16, mask: UInt8) -> Data {
        var data = Data([messageType, mask & 0x7F])
        var bigX = x.bigEndian
        var bigY = y.bigEndian
        withUnsafeBytes(of: &bigX) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &bigY) { data.append(contentsOf: $0) }
        return data
    }

    static func wheel(up: Bool, x: UInt16, y: UInt16) -> [Data] {
        let mask = up ? wheelUpMask : wheelDownMask
        return [
            packet(x: x, y: y, mask: mask),
            packet(x: x, y: y, mask: 0)
        ]
    }
}
