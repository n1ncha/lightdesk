import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct SocketError: Error, Equatable, Sendable {
    public let code: Int32
    public var message: String { String(cString: strerror(code)) }
}

/// Minimal non-blocking IPv4 UDP socket.
final class UDPSocket {
    let fd: Int32

    init(localPort: UInt16) throws {
        #if canImport(Darwin)
        let kind = SOCK_DGRAM
        #else
        let kind = Int32(SOCK_DGRAM.rawValue)
        #endif
        fd = socket(AF_INET, kind, 0)
        guard fd >= 0 else { throw SocketError(code: errno) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var on: Int32 = 1
        let size = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, size)
        // On a restart the previous socket can still be closing.
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, size)
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, size)
        // Many nodes send poll replies to port 6454 whatever port we polled from.
        // If another app holds it, any port will do: sending still works.
        if !bind(to: localPort) { _ = bind(to: 0) }
    }

    deinit { close(fd) }

    private func bind(to port: UInt16) -> Bool {
        var addr = Self.address(sin: in_addr(s_addr: 0), port: port)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #if canImport(Darwin)
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #else
                Glibc.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #endif
            }
        }
    }

    private static func address(sin: in_addr, port: UInt16) -> sockaddr_in {
        var a = sockaddr_in()
        #if canImport(Darwin)
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr = sin
        return a
    }

    func send(_ bytes: [UInt8], host: String, port: UInt16) throws {
        var ip = in_addr()
        guard inet_pton(AF_INET, host, &ip) == 1 else { throw SocketError(code: EINVAL) }
        var addr = Self.address(sin: ip, port: port)
        let sent = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if sent < 0 { throw SocketError(code: errno) }
    }

    /// Returns the next waiting packet, or nil when there is none.
    func receive() -> (bytes: [UInt8], sender: String)? {
        var buffer = [UInt8](repeating: 0, count: 2048)
        var from = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to: &from) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                recvfrom(fd, &buffer, buffer.count, 0, $0, &length)
            }
        }
        guard count >= 0 else { return nil }
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &from.sin_addr, &text, socklen_t(INET_ADDRSTRLEN))
        return (Array(buffer.prefix(count)), String(cString: text))
    }
}

public enum LocalNetwork {
    public static func isValidIPv4(_ text: String) -> Bool {
        var ip = in_addr()
        return inet_pton(AF_INET, text, &ip) == 1
    }

    /// IPv4 addresses of active Wi-Fi/Ethernet interfaces, with their netmasks.
    public static func interfaces() -> [(address: UInt32, mask: UInt32)] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result: [(UInt32, UInt32)] = []
        var next = list
        while let item = next?.pointee {
            next = item.ifa_next
            let name = String(cString: item.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("eth"),
                  let addr = item.ifa_addr, let mask = item.ifa_netmask,
                  addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            func ip(_ p: UnsafeMutablePointer<sockaddr>) -> UInt32 {
                p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
            }
            result.append((ip(addr), ip(mask)))
        }
        return result
    }

    /// Every other host on the subnet. Networks larger than /22 (such as the
    /// classic 2.x.x.x/8 Art-Net range) are narrowed to the surrounding /24.
    public static func hosts(address: UInt32, mask: UInt32) -> [String] {
        let m = ~mask > 1023 ? 0xFFFF_FF00 : mask
        let network = address & m, broadcast = network | ~m
        guard broadcast > network + 1 else { return [] }
        return ((network + 1)..<broadcast).filter { $0 != address }.map(string)
    }

    public static func string(_ ip: UInt32) -> String {
        "\(ip >> 24).\((ip >> 16) & 255).\((ip >> 8) & 255).\(ip & 255)"
    }
}
