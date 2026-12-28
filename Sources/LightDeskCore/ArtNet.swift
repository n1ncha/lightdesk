import Foundation

/// Art-Net 4 packet encoding and decoding. Only the packets a controller needs.
public enum ArtNet {
    public static let port: UInt16 = 6454
    public static let maxUniverse = 32767
    static let header: [UInt8] = Array("Art-Net".utf8) + [0]

    /// ArtDmx (OpOutput). `universe` is the 15-bit Port-Address, counted from 0.
    /// `sequence` runs 1...255; 0 would tell the node to ignore ordering.
    public static func dmx(universe: Int, sequence: UInt8, data: [UInt8]) -> [UInt8] {
        precondition((0...maxUniverse).contains(universe) && data.count <= 512)
        var body = data
        // The length must be even, and at least 2.
        if body.count < 2 { body += [UInt8](repeating: 0, count: 2 - body.count) }
        if body.count % 2 == 1 { body.append(0) }
        return header + [
            0x00, 0x50,                     // OpCode 0x5000, low byte first
            0, 14,                          // Protocol version, high byte first
            sequence, 0,                    // Sequence, physical port
            UInt8(universe & 0xFF),         // SubUni
            UInt8((universe >> 8) & 0x7F),  // Net
            UInt8(body.count >> 8), UInt8(body.count & 0xFF),
        ] + body
    }

    /// ArtPoll: asks nodes to identify themselves.
    public static func poll() -> [UInt8] {
        header + [0x00, 0x20, 0, 14, 0, 0]
    }

    /// Reads an ArtPollReply. Returns nil for any other packet.
    public static func parsePollReply(_ p: [UInt8], sender: String) -> ArtNetNode? {
        guard p.count >= 194, Array(p[0..<8]) == header, p[8] == 0x00, p[9] == 0x21 else { return nil }
        func text(_ range: Range<Int>) -> String {
            String(decoding: p[range].prefix { $0 != 0 }, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let base = (Int(p[18] & 0x7F) << 8) | (Int(p[19] & 0x0F) << 4)
        // Bit 7 of PortTypes marks a port that outputs data received from Art-Net.
        let universes = (0..<4).compactMap { i in
            p[174 + i] & 0x80 != 0 ? base | Int(p[190 + i] & 0x0F) : nil
        }
        let short = text(26..<44), long = text(44..<108)
        let name = !short.isEmpty ? short : (!long.isEmpty ? long : sender)
        return ArtNetNode(host: sender, name: name, detail: long, universes: Array(Set(universes)).sorted())
    }
}

public struct ArtNetNode: Identifiable, Equatable, Sendable {
    public var host: String
    public var name: String
    public var detail: String
    public var universes: [Int]
    public var id: String { host }

    public init(host: String, name: String, detail: String = "", universes: [Int] = []) {
        self.host = host; self.name = name; self.detail = detail; self.universes = universes
    }
}
