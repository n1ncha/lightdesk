import Foundation

/// Suggests lights for a whole song. Color-mixing lights such as the pars keep the beat, and lights
/// with fixed colors such as the Kinta follow the tune.
public enum ShowMaker {
    /// Nothing changes faster than this, because quick flashing can be dangerous.
    public static let shortestChange = 0.36

    private typealias RGB = (r: Double, g: Double, b: Double)
    /// For each idea, the colors of quiet, steady and big parts.
    private static let ideas: [(quiet: [RGB], steady: [RGB], big: [RGB])] = [
        ([(0, 0.1, 1), (0.3, 0, 1)], [(0, 0.8, 1), (0.6, 0, 1)], [(1, 0, 0), (1, 0.35, 0)]),
        ([(0.4, 0, 1), (0, 0.2, 1)], [(1, 0, 0.6), (0, 0.4, 1)], [(1, 0, 0.3), (0, 1, 1)]),
        ([(0, 0.6, 0.6), (0, 0.1, 1)], [(0, 1, 0.2), (0, 0.8, 1)], [(1, 0.7, 0), (0, 1, 0)]),
        ([(1, 0.25, 0), (0.6, 0, 0.3)], [(1, 0.45, 0), (1, 0, 0.3)], [(1, 0, 0), (1, 0, 1)]),
    ]
    public static let ideaCount = 4

    public static func make(_ analysis: SongAnalysis, title: String, bpm: Double, show: Show, idea: Int,
                            random: inout some RandomNumberGenerator)
        -> (sections: [SongSection], scenes: [LightScene]) {
        let beatLights = show.fixtures.filter { $0.profile.hasColor }.map(\.id)
        let tuneLights = show.fixtures.filter { !$0.profile.hasColor && $0.profile.colorChoices != nil }.map(\.id)
        let everyone = show.fixtures.map(\.id)
        let look = ideas[((idea % ideas.count) + ideas.count) % ideas.count]
        // Once per beat, or every other beat in fast songs.
        let onBeat = bpm > 150 ? 0.5 : 1.0
        let prefix = String(title.prefix(18))
        var scenes: [LightScene] = [], sections: [SongSection] = []

        func scene(_ name: String, fade: Double, _ build: (inout ControlState) -> Void) -> UUID {
            let full = "\(prefix): \(name)"
            if let made = scenes.first(where: { $0.name == full }) { return made.id }
            var desk = ControlState(show: show)
            desk.set(everyone, Attribute.dimmer.rawValue, to: 0)
            build(&desk)
            let new = desk.capture(name: full, fadeSeconds: fade, fixtureIDs: everyone)
            scenes.append(new)
            return new.id
        }
        func paint(_ desk: inout ControlState, _ color: RGB, level: Double, spin: String) {
            desk.set(beatLights + tuneLights, Attribute.dimmer.rawValue, to: 1)
            desk.set(beatLights, Attribute.dimmer.rawValue, to: level)
            desk.setColor(beatLights + tuneLights, r: color.r, g: color.g, b: color.b)
            for id in tuneLights {
                guard let profile = desk.fixture(id)?.profile, let channel = profile.spinChannel else { continue }
                if profile.canTurn && !analysis.notes.isEmpty {
                    // The notes turn it from here.
                    desk.set([id], channel.key, to: FixtureProfile.middlePlace)
                    continue
                }
                guard let option = channel.options?.first(where: { $0.name == spin }) else { continue }
                desk.set([id], channel.key, to: option.value)
            }
        }

        let lastBig = analysis.parts.lastIndex { $0.level == .big }
        let bigCount = analysis.parts.filter { $0.level == .big }.count
        var seen: [SongAnalysis.Level: Int] = [:]
        let names = partNames(analysis)
        for (i, part) in analysis.parts.enumerated() {
            let turn = seen[part.level, default: 0]
            seen[part.level] = turn + 1
            let which = turn % 2, letter = which == 0 ? "A" : "B"
            let id: UUID, name = names[i]
            switch part.level {
            case .quiet:
                id = scene("Quiet \(letter)", fade: 2) { desk in
                    paint(&desk, look.quiet[which], level: 0.45, spin: "Stop")
                    if !beatLights.isEmpty {
                        desk.apply(Effect(kind: .pulse, fixtureIDs: beatLights, cyclesPerBeat: 0.125, depth: 0.6, spread: 0.5))
                    }
                }
            case .steady:
                id = scene("Steady \(letter)", fade: 0.5) { desk in
                    paint(&desk, look.steady[which], level: 0.75, spin: "Slow")
                    if !beatLights.isEmpty {
                        desk.apply(Effect(kind: .pulse, fixtureIDs: beatLights, cyclesPerBeat: onBeat, depth: 0.7, spread: 0))
                    }
                }
            case .big where i == lastBig && bigCount > 1:
                id = scene("Finale", fade: 0) { desk in
                    paint(&desk, look.big[0], level: 1, spin: "Fast")
                    if !beatLights.isEmpty {
                        desk.apply(Effect(kind: .rainbow, fixtureIDs: beatLights, cyclesPerBeat: 0.125))
                        desk.apply(Effect(kind: .pulse, fixtureIDs: beatLights, cyclesPerBeat: onBeat, depth: 0.7, spread: 0))
                    }
                }
            case .big:
                id = scene("Big \(letter)", fade: 0) { desk in
                    paint(&desk, look.big[which], level: 1, spin: "Medium")
                    if beatLights.count > 1 {
                        // The lights swap on every beat.
                        let swap = onBeat / Double(beatLights.count)
                        desk.apply(Effect(kind: .chase, fixtureIDs: beatLights, cyclesPerBeat: swap))
                    } else if !beatLights.isEmpty {
                        desk.apply(Effect(kind: .pulse, fixtureIDs: beatLights, cyclesPerBeat: onBeat, depth: 0.9, spread: 0))
                    }
                }
            }
            var section = SongSection(name: name, start: part.start, sceneID: id)
            section.followsTune = tuneLights.isEmpty || analysis.notes.isEmpty ? nil : true
            sections.append(section)
        }
        let dark = scene("Dark", fade: 2) { _ in }
        let end = max(analysis.end, (sections.last?.start ?? 0) + 1)
        sections.append(SongSection(name: "End", start: end, sceneID: dark))
        // Every kind of part has its own colors and speed on the Kinta.
        var kinds: [String] = []
        for name in names where !kinds.contains(name) { kinds.append(name) }
        let styles = KintaColor.styles(for: kinds, using: &random)
        for i in sections.indices where sections[i].followsTune == true {
            guard let kind = kinds.firstIndex(of: sections[i].name) else { continue }
            sections[i].kintaColors = styles[kind].colors
            sections[i].kintaSpeed = styles[kind].speed
        }
        return (sections, scenes)
    }

    /// A guess at what each part is, from how loud it is and where it comes.
    static func partNames(_ analysis: SongAnalysis) -> [String] {
        let parts = analysis.parts, last = parts.count - 1
        var names = parts.map { $0.level == .big ? "Chorus" : "Verse" }
        guard last > 0 else { return names }
        if parts[0].level != .big || parts[1].start - parts[0].start < 25 { names[0] = "Intro" }
        if last > 1 && parts[last].level != .big { names[last] = "Outro" }
        // A bridge comes late, just before the chorus returns for the last time.
        if let end = names.lastIndex(of: "Chorus"), let i = names[..<end].lastIndex(of: "Verse"), names[..<i].contains("Verse") {
            let choruses = (0..<i).filter { names[$0] == "Chorus" && names[$0 + 1] != "Chorus" }.count
            if choruses >= 2 || (choruses == 1 && parts[i].level == .quiet) { names[i] = "Bridge" }
        }
        return names
    }
}

extension ControlState {
    /// Changes lights with fixed colors for a note: low notes are blue, high ones red and white.
    /// A light with its own set of colors goes through those instead.
    public mutating func show(note pitch: Double, on lights: Set<UUID>? = nil, colors sets: [UUID: [Int]] = [:]) {
        for f in show.fixtures where lights?.contains(f.id) != false && !f.profile.hasColor && value(f.id, Attribute.dimmer.rawValue) > 0 {
            if let set = sets[f.id] { step(f, through: set); continue }
            guard let channel = f.profile.colorChoices else { continue }
            let colors = (channel.options ?? []).filter { $0.rgb?.count == 3 }.sorted { rank($0) < rank($1) }
            guard colors.count > 1 else { continue }
            // Green gets twice the notes of the other colors.
            var slots = Array(colors.indices)
            if let green = colors.firstIndex(where: { $0.rgb == [0, 1, 0] }) { slots.insert(green, at: green) }
            var pick = slots[min(slots.count - 1, max(0, Int(pitch * Double(slots.count))))]
            // Every note should show, even if it's close to the last one.
            if channel.option(for: value(f.id, channel.key)) == colors[pick] { pick = pick > 0 ? pick - 1 : 1 }
            set([f.id], channel.key, to: colors[pick].value)
        }
    }

    private mutating func step(_ light: Fixture, through set: [Int]) {
        guard !set.isEmpty, let channel = light.profile.colorChoices else { return }
        let now = Int((value(light.id, channel.key) * 255).rounded())
        setKinta(light, set[((set.firstIndex(of: now) ?? -1) + 1) % set.count])
    }

    /// Moves lights with fixed colors on to the next one, for the wait between notes.
    public mutating func nextColor(on lights: Set<UUID>? = nil, colors sets: [UUID: [Int]] = [:]) {
        for f in show.fixtures where lights?.contains(f.id) != false && !f.profile.hasColor && value(f.id, Attribute.dimmer.rawValue) > 0 {
            if let set = sets[f.id] { step(f, through: set); continue }
            guard let channel = f.profile.colorChoices else { continue }
            let colors = (channel.options ?? []).filter { $0.rgb?.count == 3 }.sorted { rank($0) < rank($1) }
            guard colors.count > 1 else { continue }
            let now = channel.option(for: value(f.id, channel.key)).flatMap { colors.firstIndex(of: $0) } ?? -1
            set([f.id], channel.key, to: colors[(now + 1) % colors.count].value)
        }
    }

    /// Turns lights one way for a high note and the other way for a low one. Each step covers part of the
    /// way that's left, so there's always room for another. Lights that are stopped or spinning are left alone.
    public mutating func turn(isHigh: Bool, on lights: Set<UUID>? = nil, speeds: [UUID: KintaSpeed] = [:]) {
        for f in show.fixtures where lights?.contains(f.id) != false && f.profile.canTurn {
            guard let channel = f.profile.spinChannel else { continue }
            let now = value(f.id, channel.key), places = FixtureProfile.places
            guard places.contains(now) else { continue }
            glides[f.id]?.isUp = isHigh
            let end = isHigh ? places.upperBound : places.lowerBound
            set([f.id], channel.key, to: min(places.upperBound, max(places.lowerBound, now + (end - now) * (speeds[f.id]?.turn ?? 0.55))))
        }
    }

    /// Blue first, then through green, yellow and red to pink and white.
    private func rank(_ option: ChannelOption) -> Double {
        guard let c = option.rgb, let high = c.max(), let low = c.min(), high > low else { return 2 }
        let d: Double = high - low
        var hue: Double
        if high == c[0] { hue = (c[1] - c[2]) / d } else if high == c[1] { hue = 2 + (c[2] - c[0]) / d } else { hue = 4 + (c[0] - c[1]) / d }
        let turned: Double = 10 - hue
        return turned.truncatingRemainder(dividingBy: 6) / 6
    }
}
