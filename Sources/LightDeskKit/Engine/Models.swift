import Foundation

/// What a DMX channel does.
public enum Attribute: String, Codable, CaseIterable, Identifiable, Sendable {
    case dimmer, red, green, blue, white, amber, uv, warmWhite, coolWhite
    case pan, tilt, strobe, zoom, focus, gobo, colorWheel, speed, other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .uv: "UV"
        case .warmWhite: "Warm white"
        case .coolWhite: "Cool white"
        case .colorWheel: "Color wheel"
        case .speed: "Move speed"
        default: rawValue.capitalized
        }
    }

    /// Channels that emit light directly, so they are scaled when a fixture has no dimmer.
    public var isEmitter: Bool {
        switch self {
        case .red, .green, .blue, .white, .amber, .uv, .warmWhite, .coolWhite: true
        default: false
        }
    }
}

/// A named setting on a channel that works in steps, such as "Red" on a color wheel.
public struct ChannelOption: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var byte: UInt8
    /// Color it makes, as [red, green, blue] from 0 to 1. Nil if it isn't one plain color.
    public var rgb: [Double]?
    public var value: Double { Double(byte) / 255 }

    public init(_ name: String, _ byte: UInt8, rgb: [Double]? = nil) {
        self.name = name; self.byte = byte; self.rgb = rgb
    }
}

public struct ProfileChannel: Codable, Equatable, Hashable, Sendable {
    /// The fixed color that's closest to one.
    func closest(r: Double, g: Double, b: Double) -> ChannelOption? {
        func distance(_ o: ChannelOption) -> Double {
            guard let c = o.rgb, c.count == 3 else { return .infinity }
            return pow(c[0] - r, 2) + pow(c[1] - g, 2) + pow(c[2] - b, 2)
        }
        return options?.min { distance($0) < distance($1) }
    }

    public var attribute: Attribute
    /// Name shown for `.other` channels; also what tells them apart.
    public var name: String
    /// Low byte of a 16-bit pair (e.g. "pan fine").
    public var isFine: Bool
    /// Resting value, 0...1.
    public var defaultValue: Double
    /// Named settings. These channels jump between values and never fade.
    public var options: [ChannelOption]?
    /// Makes light but can't be dimmed, so it is sent as 0 whenever the light should be dark.
    public var switched: Bool?

    public init(_ attribute: Attribute, name: String? = nil, fine: Bool = false, defaultValue: Double = 0,
                options: [ChannelOption]? = nil, switched: Bool? = nil) {
        self.attribute = attribute
        self.name = name ?? attribute.label
        self.isFine = fine
        self.defaultValue = defaultValue
        self.options = options
        self.switched = switched
    }

    public var isSwitched: Bool { switched == true }

    /// The option in use for a value.
    public func option(for value: Double) -> ChannelOption? {
        options?.min { abs($0.value - value) < abs($1.value - value) }
    }

    /// Key under which the parameter's value is stored in a look.
    public var key: String { attribute == .other ? "other:\(name)" : attribute.rawValue }
}

public struct FixtureProfile: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var channels: [ProfileChannel]

    public init(id: UUID = UUID(), name: String, channels: [ProfileChannel]) {
        self.id = id; self.name = name; self.channels = channels
    }

    public func has(_ attribute: Attribute) -> Bool { channels.contains { $0.attribute == attribute } }
    public var hasColor: Bool { has(.red) && has(.green) && has(.blue) }
    public var hasPosition: Bool { has(.pan) && has(.tilt) }
    public var hasIntensity: Bool { channels.contains { $0.attribute == .dimmer || $0.attribute.isEmitter || $0.isSwitched } }
    /// Lights that are only ever on or off.
    public var isOnOff: Bool { !has(.dimmer) && channels.contains { $0.isSwitched } }
    /// Channel that spins the light. On the Mini Kinta, its low values turn the light to an exact place instead.
    public var spinChannel: ProfileChannel? { channels.first { $0.name == "Spin" } }
    public var canTurn: Bool { id == Self.miniKinta.id && spinChannel != nil }
    /// The places it can turn to, as channel values. 0 does nothing, and from 128 it spins.
    static let places = 1.0 / 255 ... 127.0 / 255
    static let middlePlace = 64.0 / 255

    /// Channel that picks from fixed colors.
    public var colorChoices: ProfileChannel? {
        channels.first { c in c.options?.contains { $0.rgb != nil } == true }
    }

    public func defaultValue(_ key: String) -> Double {
        channels.first { $0.key == key && !$0.isFine }?.defaultValue ?? 0
    }

    private static func builtIn(_ n: Int, _ name: String, _ channels: [ProfileChannel]) -> FixtureProfile {
        FixtureProfile(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!, name: name, channels: channels)
    }

    private static let rgb: [ProfileChannel] = [
        .init(.red, defaultValue: 1), .init(.green, defaultValue: 1), .init(.blue, defaultValue: 1),
    ]

    /// 7-channel mode. Mode must stay at 0 for the colors to work.
    public static let ukingPar: FixtureProfile = {
        var channels: [ProfileChannel] = [ProfileChannel(.dimmer)]
        channels += rgb
        channels.append(ProfileChannel(.strobe))
        channels.append(ProfileChannel(.other, name: "Mode"))
        channels.append(ProfileChannel(.other, name: "Mode speed"))
        return builtIn(11, "U'King 36 LED par", channels)
    }()

    // Types are spelled out here because the compiler takes over a minute to work them out itself.
    private static let kintaColors: [ChannelOption] = [
        ChannelOption("Red", 13, rgb: [1, 0, 0]),
        ChannelOption("Green", 28, rgb: [0, 1, 0]),
        ChannelOption("Blue", 43, rgb: [0, 0, 1]),
        ChannelOption("White", 58, rgb: [1, 1, 1]),
        ChannelOption("Red + Green", 73, rgb: [1, 1, 0]),
        ChannelOption("Red + Blue", 88, rgb: [1, 0, 1]),
        ChannelOption("Red + White", 103),
        ChannelOption("Green + Blue", 118, rgb: [0, 1, 1]),
        ChannelOption("Green + White", 133),
        ChannelOption("Blue + White", 148),
        ChannelOption("All four", 208),
        ChannelOption("4-color chase", 223),
        ChannelOption("7-color chase", 243),
    ]
    private static let kintaSpin: [ChannelOption] = [
        ChannelOption("Stop", 0), ChannelOption("Slow", 140), ChannelOption("Medium", 190), ChannelOption("Fast", 255),
    ]
    private static let kintaShows: [ChannelOption] = [
        ChannelOption("Off", 0), ChannelOption("Auto", 60), ChannelOption("Music", 230),
    ]

    public static let miniKinta: FixtureProfile = {
        let white: Double = 58.0 / 255
        let color = ProfileChannel(.colorWheel, name: "Kinta color", defaultValue: white, options: kintaColors, switched: true)
        let strobe = ProfileChannel(.strobe)
        let spin = ProfileChannel(.other, name: "Spin", options: kintaSpin)
        let show = ProfileChannel(.other, name: "Auto show", options: kintaShows, switched: true)
        return builtIn(12, "Chauvet Mini Kinta ILS", [color, strobe, spin, show])
    }()

    public static let builtIns: [FixtureProfile] = [
        builtIn(1, "Dimmer", [.init(.dimmer)]),
        builtIn(2, "RGB", rgb),
        builtIn(3, "RGBW", rgb + [.init(.white)]),
        builtIn(4, "RGBA", rgb + [.init(.amber)]),
        builtIn(5, "RGBWAUV", rgb + [.init(.white), .init(.amber), .init(.uv)]),
        builtIn(6, "Dimmer + RGB", [.init(.dimmer)] + rgb),
        builtIn(7, "Dimmer + RGBW", [.init(.dimmer)] + rgb + [.init(.white)]),
        builtIn(8, "Dimmer + RGB + Strobe", [.init(.dimmer)] + rgb + [.init(.strobe)]),
        builtIn(9, "Warm / cool white", [.init(.warmWhite, defaultValue: 1), .init(.coolWhite, defaultValue: 1)]),
        builtIn(10, "Moving head, 16-bit RGBW", [
            .init(.pan, defaultValue: 0.5), .init(.pan, fine: true),
            .init(.tilt, defaultValue: 0.5), .init(.tilt, fine: true),
            .init(.speed), .init(.dimmer), .init(.strobe),
        ] + rgb + [.init(.white)]),
        ukingPar, miniKinta,
    ]
}

public struct Fixture: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var profile: FixtureProfile
    /// Art-Net universe, counted from 0.
    public var universe: Int
    /// First DMX channel, counted from 1.
    public var address: Int

    public init(id: UUID = UUID(), name: String, profile: FixtureProfile, universe: Int = 0, address: Int = 1) {
        self.id = id; self.name = name; self.profile = profile
        self.universe = universe; self.address = address
    }

    public var lastAddress: Int { address + profile.channels.count - 1 }
    public func overlaps(_ other: Fixture) -> Bool {
        universe == other.universe && address <= other.lastAddress && other.address <= lastAddress
    }
}

public struct FixtureGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var fixtureIDs: [UUID]
    public init(id: UUID = UUID(), name: String, fixtureIDs: [UUID]) {
        self.id = id; self.name = name; self.fixtureIDs = fixtureIDs
    }
}

public enum EffectKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case pulse, chase, strobe, rainbow, circle
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

extension EffectKind {
    public func works(with profile: FixtureProfile) -> Bool {
        switch self {
        case .pulse: profile.hasIntensity && !profile.isOnOff
        case .chase, .strobe: profile.hasIntensity
        case .rainbow: profile.hasColor
        case .circle: profile.hasPosition
        }
    }
}

public struct Effect: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: EffectKind
    public var fixtureIDs: [UUID]
    public var cyclesPerBeat: Double
    /// How strong the effect is, 0...1.
    public var depth: Double
    /// How far the effect is offset across the fixtures, 0 (in unison)...1 (one full cycle).
    public var spread: Double

    public init(id: UUID = UUID(), kind: EffectKind, fixtureIDs: [UUID],
                cyclesPerBeat: Double = 0.5, depth: Double = 1, spread: Double = 1) {
        self.id = id; self.kind = kind; self.fixtureIDs = fixtureIDs
        self.cyclesPerBeat = cyclesPerBeat; self.depth = depth; self.spread = spread
    }
}

public typealias Look = [UUID: [String: Double]]

public struct LightScene: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var fadeSeconds: Double
    public var look: Look
    public var effects: [Effect]
    public init(id: UUID = UUID(), name: String, fadeSeconds: Double, look: Look, effects: [Effect] = []) {
        self.id = id; self.name = name; self.fadeSeconds = fadeSeconds; self.look = look; self.effects = effects
    }
}

public struct OutputTarget: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var enabled: Bool
    public init(id: UUID = UUID(), name: String, host: String, enabled: Bool = true) {
        self.id = id; self.name = name; self.host = host; self.enabled = enabled
    }
}

/// Everything that is saved to disk.
public struct Show: Codable, Equatable, Sendable {
    public var fixtures: [Fixture] = []
    public var groups: [FixtureGroup] = []
    public var scenes: [LightScene] = []
    public var customProfiles: [FixtureProfile] = []
    public var outputs: [OutputTarget] = []
    public var bpm: Double = 120
    public var songs: [Song] = []
    /// Looks to draw with on a song's grid.
    public var looks: [BlockLook] = BlockLook.starters
    /// Newest first.
    public internal(set) var deletedSongs: [DeletedSong] = []
    public var playlists: [Playlist] = []

    public init() {}

    /// Files saved by earlier versions don't have songs.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fixtures = try c.decode([Fixture].self, forKey: .fixtures)
        groups = try c.decode([FixtureGroup].self, forKey: .groups)
        scenes = try c.decode([LightScene].self, forKey: .scenes)
        customProfiles = try c.decode([FixtureProfile].self, forKey: .customProfiles)
        outputs = try c.decode([OutputTarget].self, forKey: .outputs)
        bpm = try c.decode(Double.self, forKey: .bpm)
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        looks = try c.decodeIfPresent([BlockLook].self, forKey: .looks) ?? BlockLook.starters
        deletedSongs = try c.decodeIfPresent([DeletedSong].self, forKey: .deletedSongs) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
    }

    public struct BadBackup: Error {}

    public func backupData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Reads a backup, refusing files with values the desk can't run.
    public init(backup data: Data) throws {
        let show = try JSONDecoder().decode(Show.self, from: data)
        let profiles = show.fixtures.map(\.profile) + show.customProfiles
        let colors = profiles.flatMap(\.channels).flatMap { $0.options ?? [] }.compactMap(\.rgb)
        guard (20...240).contains(show.bpm),
              show.fixtures.allSatisfy({ (0...ArtNet.maxUniverse).contains($0.universe) && (1...512).contains($0.address) }),
              profiles.allSatisfy({ (1...512).contains($0.channels.count) }),
              colors.allSatisfy({ $0.count == 3 }),
              show.scenes.flatMap(\.effects).allSatisfy({ (0...16).contains($0.cyclesPerBeat) }),
              show.songs.allSatisfy(\.isValid),
              show.looks.allSatisfy(\.isValid),
              show.deletedSongs.allSatisfy({ old in
                  old.song.isValid && old.looks.allSatisfy(\.isValid)
                      && old.scenes.flatMap(\.effects).allSatisfy { (0...16).contains($0.cyclesPerBeat) }
              })
        else { throw BadBackup() }
        self = show
    }

    public func conflicts(for fixture: Fixture) -> [Fixture] {
        fixtures.filter { $0.id != fixture.id && $0.overlaps(fixture) }
    }

    /// First gap of `count` free channels in a universe, or nil if it is full.
    public func nextFreeAddress(universe: Int, count: Int) -> Int? {
        var start = 1
        for f in fixtures.filter({ $0.universe == universe }).sorted(by: { $0.address < $1.address }) {
            if start + count - 1 < f.address { break }
            start = max(start, f.lastAddress + 1)
        }
        return start + count - 1 <= 512 ? start : nil
    }

    /// Consecutive fixtures from a start address, rolling into the next universe when one fills up.
    public static func run(of profile: FixtureProfile, count: Int, name: String, universe: Int, address: Int) -> [Fixture] {
        let size = profile.channels.count
        guard size > 0, size <= 512 else { return [] }
        var result: [Fixture] = [], u = universe, a = address
        for i in 0..<max(0, count) {
            if a + size - 1 > 512 { u += 1; a = 1 }
            guard u <= ArtNet.maxUniverse else { break }
            result.append(Fixture(name: count == 1 ? name : "\(name) \(i + 1)", profile: profile, universe: u, address: a))
            a += size
        }
        return result
    }
}

public enum ColorMath {
    public static func rgb(hue: Double, saturation: Double) -> (r: Double, g: Double, b: Double) {
        func channel(_ offset: Double) -> Double {
            let k = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
            return 1 - saturation * max(0, min(k, 4 - k, 1))
        }
        return (channel(5), channel(3), channel(1))
    }

    public static func hueSaturation(r: Double, g: Double, b: Double) -> (hue: Double, saturation: Double) {
        let high = max(r, g, b), delta = high - min(r, g, b)
        guard high > 0, delta > 0 else { return (0, 0) }
        var h: Double
        if high == r { h = (g - b) / delta } else if high == g { h = (b - r) / delta + 2 } else { h = (r - g) / delta + 4 }
        if h < 0 { h += 6 }
        return (h / 6, delta / high)
    }
}
