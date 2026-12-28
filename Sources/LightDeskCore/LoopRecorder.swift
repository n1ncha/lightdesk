import Foundation

/// What a pad does to a light while it's down.
public enum PadAction: Hashable, Sendable {
    case look(UUID)
    case off
}

/// Turns pads being played into blocks on a song's grid.
public struct LoopRecorder: Sendable {
    /// The stretch being recorded. Nothing outside it changes.
    public let from: Double
    public let to: Double
    let ruler: GridRuler
    /// Blocks start and end on multiples of this many beats, or anywhere if it's nil.
    let snap: Double?
    private var open: [UUID: (action: PadAction, start: Double)] = [:]

    /// Even a quick tap should be seen.
    static let shortest = 0.15

    public init(ruler: GridRuler, from: Double, to: Double, snap: Double?) {
        self.ruler = ruler; self.from = from; self.to = to; self.snap = snap
    }

    private func place(_ time: Double) -> Double {
        guard let snap else { return time }
        return ruler.time(ofBeat: (ruler.beat(at: time) / snap).rounded() * snap)
    }

    /// Tells what each light is being played with now. Returns whether anything was drawn.
    public mutating func play(_ active: [UUID: PadAction], at time: Double, on grid: inout SongGrid) -> Bool {
        var drew = false
        for (light, old) in open where active[light] != old.action {
            if draw(old.action, on: light, from: old.start, to: time, isWrapping: false, grid: &grid) { drew = true }
            open[light] = nil
        }
        for (light, action) in active where open[light] == nil { open[light] = (action, time) }
        return drew
    }

    /// The loop went back to its start. Pads that are still down carry on from there.
    public mutating func wrap(on grid: inout SongGrid) -> Bool {
        var drew = false
        for (light, old) in open {
            if draw(old.action, on: light, from: old.start, to: to, isWrapping: true, grid: &grid) { drew = true }
            open[light] = (old.action, from)
        }
        return drew
    }

    private func draw(_ action: PadAction, on light: UUID, from start: Double, to end: Double, isWrapping: Bool, grid: inout SongGrid) -> Bool {
        guard end > from - 0.25 else { return false }
        var a = place(start), b = isWrapping ? to : place(end)
        if a >= to - 0.01 {
            // A tap just before the loop comes around was meant for its first beat.
            if isWrapping { return false }
            let length = to - from
            a -= length; b -= length
        }
        b = max(b, a + (snap.map { $0 * 60 / ruler.bpm } ?? Self.shortest))
        a = max(a, from); b = min(b, to)
        guard b - a > SongGrid.shortest else { return false }
        switch action {
        case .look(let id): grid.paint(id, on: light, from: a, to: b)
        case .off: grid.erase(light, from: a, to: b)
        }
        return true
    }
}
