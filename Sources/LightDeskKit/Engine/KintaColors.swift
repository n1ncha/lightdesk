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

    /// A set of colors for each kind of part. Together they use every color, and each starts with a different one
    /// where there are enough.
    public static func sets(_ count: Int, using random: inout some RandomNumberGenerator) -> [[Int]] {
        guard count > 0 else { return [] }
        func deal(_ colors: [Int], _ random: inout some RandomNumberGenerator) -> [[Int]] {
            let each = min(colors.count, max(2, (colors.count + count - 1) / count))
            var deck: [Int] = [], hands = [[Int]](repeating: [], count: count)
            for _ in 0..<each {
                for i in 0..<count {
                    // One he doesn't have yet, from what's left before starting the deck again.
                    if !deck.contains(where: { !hands[i].contains($0) }) { deck += colors.shuffled(using: &random) }
                    if let at = deck.firstIndex(where: { !hands[i].contains($0) }) { hands[i].append(deck.remove(at: at)) }
                }
            }
            return hands
        }
        let vivid = deal(all.filter(\.isVivid).map(\.id), &random), pale = deal(all.filter { !$0.isVivid }.map(\.id), &random)
        return (0..<count).map { i in
            // Taking turns, so neighbors look different.
            var set: [Int] = []
            for n in 0..<max(vivid[i].count, pale[i].count) {
                if n < vivid[i].count { set.append(vivid[i][n]) }
                if n < pale[i].count { set.append(pale[i][n]) }
            }
            return set
        }
    }
}

extension BlockLook {
    /// Its color on one light.
    public func rgb(on light: Fixture?) -> [Double] {
        if light?.profile.id == FixtureProfile.miniKinta.id, let first = kintaColors?.first,
           let color = KintaColor.all.first(where: { $0.id == first }) { return color.rgb }
        return [red, green, blue]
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
