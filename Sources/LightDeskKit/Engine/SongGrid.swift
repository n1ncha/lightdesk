import Foundation

/// What a light does during a block: a color, a brightness and a movement.
public struct BlockLook: Codable, Equatable, Identifiable, Sendable {
    public enum Motion: String, Codable, CaseIterable, Sendable { case steady, beat, slow, rainbow }

    public var id: UUID
    public var name: String
    public var red, green, blue: Double
    public var level: Double
    public var motion: Motion
    /// Turns one way for high notes and the other way for low ones, instead of spinning.
    public static let turnsWithNotes = "Notes"
    public var turnsWithNotes: Bool { spin == Self.turnsWithNotes }

    /// The name of a spin setting, for lights that have one, or `turnsWithNotes`.
    public var spin: String
    /// Lights with fixed colors change with the notes of the tune.
    public var followsTune: Bool
    /// The Mini Kinta's own colors. It holds the first, or goes through them all with the notes.
    /// Nil means the look's main color, or the usual ones for notes.
    public var kintaColors: [Int]?
    public var kintaSpeed: KintaSpeed?
    /// Lights that this look keeps off. Drawing it then covers every light, on or off.
    /// Nil means it only goes on the light it's drawn on.
    public var offLights: [UUID]?

    public func keepsOff(_ light: UUID) -> Bool { offLights?.contains(light) == true }

    public init(id: UUID = UUID(), name: String, red: Double, green: Double, blue: Double, level: Double = 1,
                motion: Motion = .steady, spin: String = "Stop", followsTune: Bool = false) {
        self.id = id; self.name = name; self.red = red; self.green = green; self.blue = blue
        self.level = level; self.motion = motion; self.spin = spin; self.followsTune = followsTune
    }

    var isValid: Bool { [red, green, blue, level].allSatisfy { (0...1).contains($0) } && KintaColor.isValid(kintaColors) }

    /// The same apart from its name.
    func matches(_ other: BlockLook) -> Bool {
        var copy = other
        copy.id = id
        copy.name = name
        return copy == self
    }

    private static func starter(_ n: Int, _ name: String, _ r: Double, _ g: Double, _ b: Double,
                                _ motion: Motion = .steady, _ spin: String = "Stop") -> BlockLook {
        let id = UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", n))!
        return BlockLook(id: id, name: name, red: r, green: g, blue: b, motion: motion, spin: spin)
    }

    public static let starters: [BlockLook] = [
        starter(1, "Red", 1, 0, 0), starter(2, "Green", 0, 1, 0), starter(3, "Blue", 0, 0, 1),
        starter(4, "Purple", 1, 0, 1), starter(5, "White", 1, 1, 1),
        starter(6, "Red beat", 1, 0, 0, .beat, "Medium"), starter(7, "Blue beat", 0, 0, 1, .beat, "Medium"),
        starter(8, "Rainbow", 0, 1, 1, .rainbow, "Fast"),
    ]
}

/// A stretch of a song in which one light has a look.
public struct LightBlock: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var fixtureID: UUID
    public var lookID: UUID
    /// Seconds from the start of the song.
    public var start: Double
    public var end: Double

    public init(id: UUID = UUID(), fixtureID: UUID, lookID: UUID, start: Double, end: Double) {
        self.id = id; self.fixtureID = fixtureID; self.lookID = lookID; self.start = start; self.end = end
    }
}

/// Blocks copied from a song, to paste somewhere else in it.
public struct GridClip: Equatable, Sendable {
    /// In seconds.
    public var length: Double
    public var fixtures: [UUID]
    /// Their times count from the start of the copy.
    public var blocks: [LightBlock]

    /// What it would be if it began at `start`. A copy of one light can go on any light.
    public func placed(at start: Double, on fixture: UUID?) -> (fixtures: [UUID], blocks: [LightBlock]) {
        let other = fixtures.count == 1 ? fixture : nil
        return (other.map { [$0] } ?? fixtures, blocks.map { b in
            LightBlock(fixtureID: other ?? b.fixtureID, lookID: b.lookID, start: b.start + start, end: b.end + start)
        })
    }
}

/// A song drawn as blocks, with a track for each light. A light without a block is off.
public struct SongGrid: Codable, Equatable, Sendable {
    /// Whether the grid runs the lights, instead of the song's parts.
    public var isOn: Bool
    public private(set) var blocks: [LightBlock]

    public init(isOn: Bool = true, blocks: [LightBlock] = []) { self.isOn = isOn; self.blocks = blocks }

    /// Leftovers shorter than this would only flicker.
    static let shortest = 0.08
    static let most = 20_000

    var isValid: Bool {
        blocks.count <= Self.most && blocks.allSatisfy { $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start }
    }

    public func block(for fixture: UUID, at time: Double) -> LightBlock? {
        blocks.first { $0.fixtureID == fixture && $0.start <= time && time < $0.end }
    }

    /// The look of each light that's on.
    public func looks(at time: Double) -> [UUID: UUID] {
        var result: [UUID: UUID] = [:]
        for b in blocks where b.start <= time && time < b.end { result[b.fixtureID] = b.lookID }
        return result
    }

    public mutating func erase(_ fixture: UUID, from: Double, to: Double) {
        guard to > from else { return }
        var kept: [LightBlock] = []
        for b in blocks {
            guard b.fixtureID == fixture, b.start < to, b.end > from else { kept.append(b); continue }
            if from - b.start > Self.shortest { var left = b; left.end = from; kept.append(left) }
            if b.end - to > Self.shortest { var right = b; right.id = UUID(); right.start = to; kept.append(right) }
        }
        blocks = kept
    }

    /// Draws over whatever was there.
    public mutating func paint(_ look: UUID, on fixture: UUID, from: Double, to: Double) {
        let from = max(0, from)
        guard to - from > Self.shortest, blocks.count < Self.most - 2 else { return }
        erase(fixture, from: from, to: to)
        blocks.append(LightBlock(fixtureID: fixture, lookID: look, start: from, end: to))
    }

    public func copy(_ fixtures: [UUID], from: Double, to: Double) -> GridClip {
        let inside = blocks.filter { fixtures.contains($0.fixtureID) && $0.start < to && $0.end > from }
        return GridClip(length: max(0, to - from), fixtures: fixtures, blocks: inside.map { b in
            LightBlock(fixtureID: b.fixtureID, lookID: b.lookID, start: max(from, b.start) - from, end: min(to, b.end) - from)
        })
    }

    /// Replaces what was there, so empty places in the copy are empty here too.
    public mutating func paste(_ clip: GridClip, at start: Double, on fixture: UUID? = nil) {
        let new = clip.placed(at: start, on: fixture)
        guard blocks.count + new.blocks.count + 2 * new.fixtures.count < Self.most else { return }
        for id in new.fixtures { erase(id, from: start, to: start + clip.length) }
        for b in new.blocks { paint(b.lookID, on: b.fixtureID, from: b.start, to: b.end) }
    }

    /// Draws a look on one light, or on every light if the look says which ones are on.
    public mutating func draw(_ look: BlockLook, on fixture: UUID, of lights: [UUID], from: Double, to: Double) {
        guard look.offLights != nil else { paint(look.id, on: fixture, from: from, to: to); return }
        for light in lights {
            if look.keepsOff(light) { erase(light, from: from, to: to) } else { paint(look.id, on: light, from: from, to: to) }
        }
    }

    /// Repeats a stretch right after itself, replacing what was there.
    public mutating func repeatStretch(from: Double, to: Double) {
        let length = to - from
        let source = blocks.filter { $0.start < to && $0.end > from }
        guard length > 0, blocks.count + source.count < Self.most else { return }
        for id in Set(blocks.map(\.fixtureID)) { erase(id, from: to, to: to + length) }
        for b in source {
            paint(b.lookID, on: b.fixtureID, from: max(from, b.start) + length, to: min(to, b.end) + length)
        }
    }

    /// Takes one stretch from another version of the grid, and leaves the rest alone.
    public mutating func copyStretch(from: Double, to: Double, of other: SongGrid) {
        for id in Set(blocks.map(\.fixtureID)) { erase(id, from: from, to: to) }
        for b in other.blocks where b.start < to && b.end > from {
            paint(b.lookID, on: b.fixtureID, from: max(from, b.start), to: min(to, b.end))
        }
    }

    public func isSame(as other: SongGrid, from: Double, to: Double) -> Bool {
        func stretch(_ grid: SongGrid) -> [String] {
            grid.blocks.filter { $0.end - from > 0.01 && to - $0.start > 0.01 }.map { b in
                "\(b.fixtureID) \(b.lookID) \(Int((max(from, b.start) * 100).rounded())) \(Int((min(to, b.end) * 100).rounded()))"
            }.sorted()
        }
        return stretch(self) == stretch(other)
    }

    mutating func shift(by seconds: Double) {
        blocks = blocks.compactMap { block in
            var moved = block
            moved.start = max(0, block.start + seconds)
            moved.end = block.end + seconds
            return moved.end - moved.start > Self.shortest ? moved : nil
        }
    }

    mutating func swapLook(_ old: UUID, for new: UUID) { for i in blocks.indices where blocks[i].lookID == old { blocks[i].lookID = new } }
    public mutating func removeLook(_ id: UUID) { blocks.removeAll { $0.lookID == id } }
    public mutating func removeFixtures(_ ids: Set<UUID>) { blocks.removeAll { ids.contains($0.fixtureID) } }
}

/// Where the grid's lines fall. Beats when the song's speed is known, and half seconds until then.
public struct GridRuler: Equatable, Sendable {
    public let bpm: Double
    public let one: Double
    public let hasBeat: Bool

    public init(_ song: Song) {
        hasBeat = song.bpm != nil && song.beatOne != nil
        bpm = hasBeat ? song.bpm ?? 120 : 120
        one = hasBeat ? song.beatOne ?? 0 : 0
    }

    public func beat(at time: Double) -> Double { (time - one) * bpm / 60 }
    func bar(at time: Double) -> Int { Int((beat(at: time) / 4 + 1e-6).rounded(.down)) }
    public func time(ofBeat beat: Double) -> Double { one + beat * 60 / bpm }
    /// The bar that the song starts in. A bar is four beats.
    public var firstBar: Int { Int((beat(at: 0) / 4 + 1e-6).rounded(.down)) }

    /// Cell sizes in beats. Blinking on cells this long stays slower than three flashes a second, except on
    /// quarter beats, where `FlashGuard` leaves some out.
    public var cells: [Double] {
        let usual = [0.5, 1, 2, 4].filter { $0 * 60 / bpm >= 0.18 }
        return hasBeat && usual.first == 0.5 ? [0.25] + usual : usual
    }

    /// The whole cells touched between two times.
    public func snap(_ a: Double, _ b: Double, cell: Double) -> (from: Double, to: Double) {
        let low = (beat(at: min(a, b)) / cell + 1e-6).rounded(.down)
        let high = (beat(at: max(a, b)) / cell + 1e-6).rounded(.down) + 1
        return (max(0, time(ofBeat: low * cell)), time(ofBeat: high * cell))
    }
}

extension SongGrid {
    /// Draws a song's parts as blocks, adding any looks they need to `looks`.
    public static func from(_ song: Song, show: Show, length: Double, looks: inout [BlockLook]) -> SongGrid {
        var grid = SongGrid()
        var desk = ControlState(show: show)
        let ruler = GridRuler(song)

        func add(_ look: BlockLook) -> UUID {
            if let same = looks.first(where: { $0.matches(look) }) { return same.id }
            looks.append(look)
            return look.id
        }

        for (i, section) in song.sections.enumerated() {
            let end = i + 1 < song.sections.count ? song.sections[i + 1].start : max(length, section.start + 5)
            desk.play(section)
            let scene = desk.capture(name: "", fadeSeconds: 0, fixtureIDs: show.fixtures.map(\.id))
            let sceneName = show.scenes.first { $0.id == section.sceneID }?.name ?? section.name
            let name = sceneName.hasPrefix(String(song.title.prefix(18)) + ": ") ? String(sceneName.dropFirst(song.title.prefix(18).count + 2)) : sceneName

            for light in show.fixtures {
                guard let values = scene.look[light.id], let level = values[Attribute.dimmer.rawValue], level > 0.02 else { continue }
                let effects = scene.effects.filter { $0.fixtureIDs.contains(light.id) }
                var look = BlockLook(name: name, red: values["red"] ?? 1, green: values["green"] ?? 1, blue: values["blue"] ?? 1, level: level)
                if !light.profile.hasColor {
                    look.name = "\(name) \(light.name)"
                    look.level = 1
                    if let channel = light.profile.colorChoices, let value = values[channel.key] {
                        let color = channel.option(for: value)?.rgb ?? [1, 1, 1]
                        (look.red, look.green, look.blue) = (color[0], color[1], color[2])
                    }
                    if let channel = light.profile.channels.first(where: { $0.name == "Spin" }), let value = values[channel.key] {
                        let isPlace = light.profile.canTurn && FixtureProfile.places.contains(value)
                        look.spin = isPlace ? BlockLook.turnsWithNotes : channel.option(for: value)?.name ?? "Stop"
                    }
                    look.followsTune = section.followsTune == true
                    if look.followsTune, light.profile.id == FixtureProfile.miniKinta.id, let colors = section.kintaColors {
                        look.name = "\(section.name) \(light.name)"
                        look.setKintaColors(colors)
                        look.kintaSpeed = section.kintaSpeed
                    }
                }
                if effects.contains(where: { $0.kind == .rainbow }) {
                    look.motion = .rainbow
                } else if let pulse = effects.first(where: { $0.kind == .pulse }) {
                    look.motion = pulse.cyclesPerBeat >= 0.5 ? .beat : .slow
                }

                // Lights that take turns get a block for each turn.
                if let chase = effects.first(where: { $0.kind == .chase }), chase.fixtureIDs.count > 1, ruler.hasBeat,
                   let place = chase.fixtureIDs.firstIndex(of: light.id) {
                    let count = Double(chase.fixtureIDs.count)
                    let turn = 1 / (max(0.01, chase.cyclesPerBeat) * count)
                    if turn * 60 / ruler.bpm >= 0.18 {
                        let id = add(look)
                        var round = (ruler.beat(at: section.start) / (turn * count)).rounded(.down)
                        while grid.blocks.count < 8000 {
                            let on = (round * count + Double(place)) * turn
                            let from = max(section.start, ruler.time(ofBeat: on)), to = min(end, ruler.time(ofBeat: on + turn))
                            if ruler.time(ofBeat: round * count * turn) >= end { break }
                            if to > from { grid.paint(id, on: light.id, from: from, to: to) }
                            round += 1
                        }
                        continue
                    }
                }
                grid.paint(add(look), on: light.id, from: section.start, to: end)
            }
        }
        return grid
    }
}
