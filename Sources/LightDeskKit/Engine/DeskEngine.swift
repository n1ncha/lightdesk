import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Runs a `ControlState` in real time and sends it out as Art-Net.
///
/// Output runs on its own queue, so a busy screen can't make fades stutter.
/// `lock` guards `state`, `frames`, `status` and `nodes`; everything else belongs to `queue`.
public final class DeskEngine: @unchecked Sendable {
    public struct Status: Equatable, Sendable {
        public var packetsPerSecond = 0
        /// Last send failure per host, removed once a send succeeds.
        public var errors: [String: SocketError] = [:]
        public init() {}
    }

    static let frameRate = 40.0
    static let keepAlive = 0.8

    private let lock = NSLock()
    private var state: ControlState
    private var frames: [Int: [UInt8]] = [:]
    private var status = Status()
    private var nodes: [String: ArtNetNode] = [:]

    private let queue = DispatchQueue(label: "LightDesk.output", qos: .userInteractive)
    private let localPort, remotePort: UInt16
    private var socket: UDPSocket?
    private var reader: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var lastTick = 0.0
    private var sent: [Int: Sent] = [:]
    private var packets = 0
    private var countStart = 0.0

    private struct Sent {
        var frame: [UInt8] = []
        var targets: [String] = []
        var time = 0.0
        var repeats = 0
        var sequence: UInt8 = 0
    }

    public init(state: ControlState, localPort: UInt16 = ArtNet.port, remotePort: UInt16 = ArtNet.port) {
        self.state = state
        self.localPort = localPort
        self.remotePort = remotePort
    }

    /// Changes the desk and returns the result.
    @discardableResult
    public func edit(_ body: (inout ControlState) -> Void) -> ControlState {
        lock.lock(); defer { lock.unlock() }
        body(&state)
        return state
    }

    public func snapshot() -> (state: ControlState, frames: [Int: [UInt8]], status: Status, nodes: [ArtNetNode]) {
        lock.lock(); defer { lock.unlock() }
        return (state, frames, status, nodes.values.sorted { $0.name < $1.name })
    }

    /// Starts output, or restarts it with a new socket (iPadOS may close ours in the background).
    public func start() {
        queue.async { [self] in
            tearDown()
            openSocket()
            lastTick = now()
            countStart = lastTick
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: 1 / Self.frameRate, leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    public func stop() { queue.async { [self] in tearDown() } }

    /// Asks every host on the local network to identify itself, one at a time.
    /// Broadcasting would be simpler, but iPadOS needs a special entitlement from Apple for that.
    public func scan(extraHosts: [String] = []) {
        let hosts = extraHosts + LocalNetwork.interfaces().flatMap { LocalNetwork.hosts(address: $0.address, mask: $0.mask) }
        lock.lock(); nodes = [:]; lock.unlock()
        let poll = ArtNet.poll()
        // Two passes: the first packet to a host is often lost while its address is resolved.
        for pass in 0..<2 {
            for (i, start) in stride(from: 0, to: hosts.count, by: 16).enumerated() {
                let batch = hosts[start..<min(start + 16, hosts.count)]
                queue.asyncAfter(deadline: .now() + Double(pass) * 1.5 + Double(i) * 0.02) { [self] in
                    for host in batch { try? socket?.send(poll, host: host, port: remotePort) }
                }
            }
        }
    }

    // MARK: On `queue`

    private func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func tearDown() {
        timer?.cancel(); timer = nil
        reader?.cancel(); reader = nil
        socket = nil
    }

    private func openSocket() {
        guard let s = try? UDPSocket(localPort: localPort) else { return }
        let r = DispatchSource.makeReadSource(fileDescriptor: s.fd, queue: queue)
        r.setEventHandler { [weak self] in self?.receive(from: s) }
        // Keeps the descriptor open until the source is really finished with it.
        r.setCancelHandler { withExtendedLifetime(s) {} }
        r.resume()
        socket = s
        reader = r
    }

    private func receive(from s: UDPSocket) {
        while let packet = s.receive() {
            guard let node = ArtNet.parsePollReply(packet.bytes, sender: packet.sender) else { continue }
            lock.lock()
            // Nodes with more than four ports send one reply per group of ports.
            var merged = node
            merged.universes = Array(Set(node.universes + (nodes[node.host]?.universes ?? []))).sorted()
            nodes[node.host] = merged
            lock.unlock()
        }
    }

    private func tick() {
        let time = now()
        lock.lock()
        // After a long stall, carry on from where we were instead of jumping ahead.
        state.advance(by: min(0.25, time - lastTick))
        let rendered = state.render()
        let targets = state.show.outputs.filter(\.enabled).map(\.host)
        frames = rendered
        lock.unlock()
        lastTick = time

        if socket == nil { openSocket() }
        var failures: [String: SocketError] = [:]
        for (universe, frame) in rendered {
            sendIfNeeded(universe, frame, targets, time, &failures)
        }
        // A universe that is no longer used goes dark; nodes would otherwise hold its last look.
        for universe in Array(sent.keys) where rendered[universe] == nil {
            sendIfNeeded(universe, [UInt8](repeating: 0, count: 512), targets, time, &failures)
            if sent[universe]?.repeats == 0 { sent[universe] = nil }
        }

        lock.lock()
        for host in targets where failures[host] == nil && attempted.contains(host) { status.errors[host] = nil }
        for (host, error) in failures { status.errors[host] = error }
        status.errors = status.errors.filter { targets.contains($0.key) }
        if time - countStart >= 1 {
            status.packetsPerSecond = Int((Double(packets) / (time - countStart)).rounded())
            packets = 0
            countStart = time
        }
        lock.unlock()
        attempted.removeAll(keepingCapacity: true)
    }

    private var attempted: Set<String> = []

    /// Sends on every change, repeats the last frame three times in case Wi-Fi drops one,
    /// then refreshes a still picture every 0.8 s as the Art-Net spec asks.
    private func sendIfNeeded(_ universe: Int, _ frame: [UInt8], _ targets: [String], _ time: Double,
                              _ failures: inout [String: SocketError]) {
        var s = sent[universe] ?? Sent()
        if s.frame != frame || s.targets != targets {
            s.frame = frame; s.targets = targets; s.repeats = 3
        } else if s.repeats > 0 {
            s.repeats -= 1
        } else if time - s.time < Self.keepAlive {
            return
        }
        s.time = time
        s.sequence = s.sequence == 255 ? 1 : s.sequence + 1
        sent[universe] = s
        let packet = ArtNet.dmx(universe: universe, sequence: s.sequence, data: frame)
        for host in targets {
            attempted.insert(host)
            do { try socket?.send(packet, host: host, port: remotePort); packets += 1 }
            catch let error as SocketError { failures[host] = error }
            catch {}
        }
    }
}
