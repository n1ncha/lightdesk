import Foundation

/// Every color the Mini Kinta can hold: its red, green, blue and white, and all their mixes.
public struct KintaColor: Identifiable, Equatable, Sendable {
    /// The channel value.
    public let id: Int
    public let name: String
    /// The LEDs that are on, for drawing it.
    public let parts: [[Double]]

    /// One LED or two without white. These are the easiest to tell apart.
    var isVivid: Bool { parts.count < 3 && !parts.contains([1, 1, 1]) }

    /// Roughly how it looks from far away.
    public var rgb: [Double] {
        if isVivid { return (0..<3).map { i in parts.map { $0[i] }.max() ?? 0 } }
        return (0..<3).map { i in parts.map { $0[i] }.reduce(0, +) / Double(max(1, parts.count)) }
    }

    public static let all: [KintaColor] = {
        let red: [Double] = [1, 0, 0], green: [Double] = [0, 1, 0], blue: [Double] = [0, 0, 1], white: [Double] = [1, 1, 1]
        return [
            KintaColor(id: 13, name: "Red", parts: [red]),
            KintaColor(id: 28, name: "Green", parts: [green]),
            KintaColor(id: 43, name: "Blue", parts: [blue]),
            KintaColor(id: 58, name: "White", parts: [white]),
            KintaColor(id: 73, name: "Red and green", parts: [red, green]),
            KintaColor(id: 88, name: "Red and blue", parts: [red, blue]),
            KintaColor(id: 103, name: "Red and white", parts: [red, white]),
            KintaColor(id: 118, name: "Green and blue", parts: [green, blue]),
            KintaColor(id: 133, name: "Green and white", parts: [green, white]),
            KintaColor(id: 148, name: "Blue and white", parts: [blue, white]),
            KintaColor(id: 163, name: "Red, green and blue", parts: [red, green, blue]),
            KintaColor(id: 178, name: "Red, green and white", parts: [red, green, white]),
            KintaColor(id: 193, name: "Green, blue and white", parts: [green, blue, white]),
            KintaColor(id: 208, name: "All four", parts: [red, green, blue, white]),
        ]
    }()

    static func isValid(_ palette: [Int]?) -> Bool {
        guard let palette else { return true }
        return !palette.isEmpty && palette.count <= all.count && palette.allSatisfy { value in all.contains { $0.id == value } }
    }

    /// Colors and a speed for each kind of part, so they all feel different. No two start with the same color.
    static func styles(for kinds: [String], using random: inout some RandomNumberGenerator) -> [KintaStyle] {
        let leads = all.filter(\.isVivid).shuffled(using: &random)
        var used = Set<Int>()
        return kinds.enumerated().map { i, kind in
            let lead = leads[i % leads.count]
            var colors = [lead.id]
            let speed: KintaSpeed
            switch kind {
            case "Chorus":
                // A chase through all the strongest colors and white, in a different order for each song.
                colors = chase(from: lead.id, using: &random)
                speed = .wild
            case "Verse":
                colors += mates(of: lead, 2, not: used, using: &random)
                speed = .medium
            default:
                colors += mates(of: lead, 1, not: used, using: &random)
                speed = .slow
            }
            used.formUnion(colors)
            return KintaStyle(colors: colors, speed: speed)
        }
    }

    /// The seven strongest colors.
    static func chase(from first: Int, using random: inout some RandomNumberGenerator) -> [Int] {
        [first] + all.filter { ($0.isVivid || $0.parts == [[1, 1, 1]]) && $0.id != first }.shuffled(using: &random).map(\.id)
    }

    /// Paler colors that go with one, because they share its LEDs. Ones other parts don't have come first.
    private static func mates(of lead: KintaColor, _ count: Int, not used: Set<Int>, using random: inout some RandomNumberGenerator) -> [Int] {
        var scored: [(id: Int, score: Double)] = []
        for color in all where !color.isVivid {
            let shared = Double(color.parts.filter { lead.parts.contains($0) }.count)
            let total = Double(color.parts.count + lead.parts.count) - shared
            let luck = Double.random(in: 0..<0.3, using: &random)
            scored.append((color.id, shared / total + luck - (used.contains(color.id) ? 0.5 : 0)))
        }
        return scored.sorted { $0.score > $1.score }.prefix(count).map(\.id)
    }
}

/// How busy the Kinta is while it follows the notes. Looks without one change color on every note.
public enum KintaSpeed: String, Codable, CaseIterable, Sendable {
    case slow, medium, fast, wild

    /// The shortest time a color stays, in seconds. Notes are never closer than `ShowMaker.shortestChange`.
    var hold: Double {
        switch self { case .slow: 3; case .medium: 1; case .fast: 0; case .wild: ShowMaker.shortestChange }
    }
    /// When to change without waiting for a note.
    var longest: Double {
        switch self { case .slow: 6; case .medium: 2.5; case .fast: 1.2; case .wild: ShowMaker.shortestChange }
    }
    /// How much of the way that's left it turns for a note.
    var turn: Double {
        switch self { case .slow: 0.3; case .medium: 0.5; case .fast: 0.75; case .wild: 0.85 }
    }
    /// How long it takes to glide from one end to the other.
    var glide: Double {
        switch self { case .slow: 9; case .medium: 4.5; case .fast: 2.2; case .wild: 1.2 }
    }
}

extension KintaSpeed {
    /// Wild has a burst of blinks when it starts, and then every so often.
    static func isBurst(_ seconds: Double) -> Bool { seconds >= 0 && seconds.truncatingRemainder(dividingBy: 8) < 2 }
}

struct KintaStyle: Equatable, Sendable {
    var colors: [Int]
    var speed: KintaSpeed
}

extension SongSection {
    /// The way version 26 made a chorus. Nothing else has five colors and this speed on a part.
    var isPlainChorus: Bool { name == "Chorus" && kintaSpeed == .fast && kintaColors?.count == 5 }
}

extension Song {
    var canHaveWildChorus: Bool { sections.contains(where: \.isPlainChorus) }

    /// Gives a show from version 26 the chorus that newer shows get. Everything else stays, and so do other songs:
    /// their looks aren't changed, because this song gets new ones.
    mutating func makeChorusWild(looks: inout [BlockLook], using random: inout some RandomNumberGenerator) {
        guard let old = sections.first(where: \.isPlainChorus)?.kintaColors, let first = old.first else { return }
        let chase = KintaColor.chase(from: first, using: &random)
        for i in sections.indices where sections[i].isPlainChorus && sections[i].kintaColors == old {
            sections[i].kintaColors = chase
            sections[i].kintaSpeed = .wild
        }
        let used = Set(grid?.blocks.map(\.lookID) ?? [])
        for look in looks where used.contains(look.id) && look.kintaSpeed == .fast && look.kintaColors == old {
            var new = look
            new.id = UUID()
            new.kintaColors = chase
            new.kintaSpeed = .wild
            looks.append(new)
            grid?.swapLook(look.id, for: new.id)
        }
    }
}

extension BlockLook {
    /// The colors that one light really makes with this look, in order. Each is a list of the LEDs that are on.
    /// Empty means it's off. Without notes to follow, a light holds its first color.
    public func colors(on light: Fixture, hasNotes: Bool) -> [[[Double]]] {
        if keepsOff(light.id) { return [] }
        let own = [[red, green, blue]]
        if light.profile.hasColor {
            guard motion == .rainbow else { return [own] }
            return (0..<6).map { i in let c = ColorMath.rgb(hue: Double(i) / 6, saturation: 1); return [[c.r, c.g, c.b]] }
        }
        guard let channel = light.profile.colorChoices else { return [own] }
        let isKinta = light.profile.id == FixtureProfile.miniKinta.id, changes = followsTune && hasNotes
        func leds(_ option: ChannelOption) -> [[Double]] {
            (isKinta ? KintaColor.all.first { $0.id == Int(option.byte) }?.parts : nil) ?? [option.rgb ?? own[0]]
        }
        if isKinta, let kintaColors {
            let all = kintaColors.compactMap { id in KintaColor.all.first { $0.id == id }?.parts }
            return changes ? all : Array(all.prefix(1))
        }
        if changes { return (channel.options ?? []).filter { $0.rgb?.count == 3 }.map(leds) }
        return channel.closest(r: red, g: green, b: blue).map { [leds($0)] } ?? [own]
    }

    /// One plain color for it on a light: the first that the light really makes.
    public func rgb(on light: Fixture?) -> [Double] {
        guard let light, !light.profile.hasColor, let first = colors(on: light, hasNotes: false).first else { return [red, green, blue] }
        if first.count == 1 { return first[0] }
        return KintaColor.all.first { $0.parts == first }?.rgb ?? first[0]
    }

    /// Picks a color for the Kinta. With the notes, he can have several.
    public mutating func tapKintaColor(_ color: Int) {
        var new = kintaColors ?? []
        if let i = new.firstIndex(of: color) { new.remove(at: i) } else if followsTune { new.append(color) } else { new = [color] }
        kintaColors = new.isEmpty ? nil : new
    }

    /// The block is drawn in the first color.
    public mutating func setKintaColors(_ colors: [Int]?) {
        kintaColors = colors
        if let first = colors?.first, let rgb = KintaColor.all.first(where: { $0.id == first })?.rgb { (red, green, blue) = (rgb[0], rgb[1], rgb[2]) }
    }
}
