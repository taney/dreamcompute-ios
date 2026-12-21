import Foundation

enum BridgeSubprotocol: String, Equatable {
    case binary
    case base64
}

enum BridgeFraming {
    static let defaultChunkSize = 16 * 1024

    static func detectSubprotocol(_ raw: String?) -> BridgeSubprotocol {
        guard let raw else { return .binary }
        let lowered = raw.lowercased()
        if lowered.contains("base64") { return .base64 }
        return .binary
    }

    static func tcpToWebSocketPayload(_ data: Data, subprotocol: BridgeSubprotocol) -> Data {
        switch subprotocol {
        case .binary:
            return data
        case .base64:
            return Data(data.base64EncodedString().utf8)
        }
    }

    static func webSocketToTCPPayload(_ data: Data, subprotocol: BridgeSubprotocol) -> Data? {
        switch subprotocol {
        case .binary:
            return data
        case .base64:
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            return Data(base64Encoded: text, options: [.ignoreUnknownCharacters])
        }
    }

    static func chunk(_ data: Data, size: Int = defaultChunkSize) -> [Data] {
        guard size > 0 else { return data.isEmpty ? [] : [data] }
        if data.isEmpty { return [] }
        var chunks: [Data] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + size, data.count)
            chunks.append(data.subdata(in: offset..<end))
            offset = end
        }
        return chunks
    }

    static func encodeFrames(fromTCP data: Data, subprotocol: BridgeSubprotocol, chunkSize: Int = defaultChunkSize) -> [Data] {
        chunk(data, size: chunkSize).map { tcpToWebSocketPayload($0, subprotocol: subprotocol) }
    }

    static func decodeFrames(_ frames: [Data], subprotocol: BridgeSubprotocol) -> Data {
        var output = Data()
        for frame in frames {
            if let payload = webSocketToTCPPayload(frame, subprotocol: subprotocol) {
                output.append(payload)
            }
        }
        return output
    }
}
