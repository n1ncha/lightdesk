import Foundation

/// The whole desk as a value: the show, live levels, fades, effects and masters.
/// Pure logic with no clock or network, so every behaviour can be tested directly.
public struct ControlState: Sendable {
    struct Fade: Sendable { var from, to, elapsed, duration: Double }

    public var show: Show
    public private(set) var live: Look = [:]
    private var fades: [UUID: [String: Fade]] = [:]
    public private(set) var effects: [Effect] = []
    /// Lights gliding between notes: which way, and for how much longer unless `glide` is called again.
    struct Glide: Sendable { var isUp: Bool, left: Double, seconds: Double }
    var glides: [UUID: Glide] = [:]
    /// Seconds since each light's last blink began.
    private var blinks: [UUID: Double] = [:]
    static let blinkSeconds = 0.14
    public var master = 1.0
    public var blackout = false
    /// Raw channel overrides: universe -> channel (from 1) -> value.
    public private(set) var overrides: [Int: [Int: UInt8]] = [:]
    public private(set) var beats = 0.0
    public private(set) var activeSceneID: UUID?

    public init(show: Show = Show()) { self.show = show }

    /// Something that keeps every light dark, whatever the rest of the desk says.
    public enum DarkReason: Equatable, Sendable { case blackout, masterDown, masterLow }

    public var darkReason: DarkReason? {
        if blackout { return .blackout }
        return master < 0.005 ? .masterDown : master < 0.1 ? .masterLow : nil
    }

    /// Undoes whatever `darkReason` says.
    public mutating func endDarkness() {
        if blackout { blackout = false } else if darkReason != nil { master = 1 }
    }

    public var isFading: Bool { !fades.isEmpty }
    public var universes: Set<Int> { Set(show.fixtures.map(\.universe)).union(overrides.keys) }
    public func fixture(_ id: UUID) -> Fixture? { show.fixtures.first { $0.id == id } }

    // MARK: Levels

    public func value(_ id: UUID, _ key: String) -> Double {
        live[id]?[key] ?? fixture(id)?.profile.defaultValue(key) ?? 0
    }

    public mutating func set(_ ids: [UUID], _ key: String, to value: Double) {
        for id in ids {
            live[id, default: [:]][key] = min(1, max(0, value))
            fades[id]?[key] = nil
            if fades[id]?.isEmpty == true { fades[id] = nil }
        }
    }

    public mutating func setColor(_ ids: [UUID], r: Double, g: Double, b: Double) {
        set(ids, Attribute.red.rawValue, to: r)
        set(ids, Attribute.green.rawValue, to: g)
        set(ids, Attribute.blue.rawValue, to: b)
        // Lights with fixed colors take the closest one they have.
        for id in ids {
            guard let channel = fixture(id)?.profile.colorChoices else { continue }
            func distance(_ o: ChannelOption) -> Double {
                guard let c = o.rgb, c.count == 3 else { return .infinity }
                return pow(c[0] - r, 2) + pow(c[1] - g, 2) + pow(c[2] - b, 2)
            }
            if let best = channel.options?.min(by: { distance($0) < distance($1) }) {
                set([id], channel.key, to: best.value)
            }
        }
    }

    /// Returns fixtures to their resting values and stops their effects.
    public mutating func reset(_ ids: [UUID]) {
        for id in ids { live[id] = nil; fades[id] = nil }
        removeFromEffects(Set(ids))
    }

    // MARK: Effects

    /// Applies an effect, replacing the same kind of effect on those fixtures.
    public mutating func apply(_ effect: Effect) {
        removeFromEffects(Set(effect.fixtureIDs), kind: effect.kind)
        effects.append(effect)
    }

    public mutating func updateEffect(_ effect: Effect) {
        if let i = effects.firstIndex(where: { $0.id == effect.id }) { effects[i] = effect }
    }

    public mutating func removeEffect(_ id: UUID) { effects.removeAll { $0.id == id } }

    private mutating func removeFromEffects(_ ids: Set<UUID>, kind: EffectKind? = nil) {
        for i in effects.indices where kind == nil || effects[i].kind == kind {
            effects[i].fixtureIDs.removeAll(where: ids.contains)
        }
        effects.removeAll { $0.fixtureIDs.isEmpty }
    }

    // MARK: Scenes

    /// Captures the current look of the given fixtures, using where fades are heading.
    public func capture(name: String, fadeSeconds: Double, fixtureIDs: [UUID]) -> LightScene {
        var look: Look = [:]
        for f in show.fixtures where fixtureIDs.contains(f.id) {
            var values: [String: Double] = [:]
            for key in Set(f.profile.channels.map(\.key)).union([Attribute.dimmer.rawValue]) {
                values[key] = fades[f.id]?[key]?.to ?? value(f.id, key)
            }
            look[f.id] = values
        }
        let kept: [Effect] = effects.compactMap { effect in
            var copy = effect
            copy.fixtureIDs.removeAll { look[$0] == nil }
            return copy.fixtureIDs.isEmpty ? nil : copy
        }
        return LightScene(name: name, fadeSeconds: fadeSeconds, look: look, effects: kept)
    }

    /// Fades to a scene. Fixtures the scene doesn't contain are left alone.
    public mutating func recall(_ scene: LightScene) {
        let dimmer = Attribute.dimmer.rawValue
        for (id, target) in scene.look {
            guard let profile = fixture(id)?.profile else { continue }
            let stepped = Set(profile.channels.filter { $0.options != nil }.map(\.key))
            let wasDark = value(id, dimmer) == 0
            let goesDark = target[dimmer] == 0
            fades[id] = nil
            for (key, to) in target {
                let from = value(id, key)
                if key != dimmer {
                    // A dark fixture takes its color and position before it fades up;
                    // one that is fading out keeps them until it is dark.
                    if wasDark { live[id, default: [:]][key] = to; continue }
                    if goesDark { continue }
                }
                if scene.fadeSeconds <= 0 || from == to || stepped.contains(key) {
                    live[id, default: [:]][key] = to
                } else {
                    fades[id, default: [:]][key] = Fade(from: from, to: to, elapsed: 0, duration: scene.fadeSeconds)
                }
            }
        }
        removeFromEffects(Set(scene.look.keys))
        for var effect in scene.effects {
            effect.id = UUID()
            effect.fixtureIDs.removeAll { fixture($0) == nil }
            if !effect.fixtureIDs.isEmpty { effects.append(effect) }
        }
        activeSceneID = scene.id
    }

    /// Steps through the scene list, wrapping at the ends.
    public mutating func step(by offset: Int) {
        guard !show.scenes.isEmpty else { return }
        let count = show.scenes.count
        let next: Int
        if let i = show.scenes.firstIndex(where: { $0.id == activeSceneID }) {
            next = ((i + offset) % count + count) % count
        } else {
            next = offset >= 0 ? 0 : count - 1
        }
        recall(show.scenes[next])
    }

    // MARK: Patch

    public mutating func removeFixtures(_ ids: Set<UUID>) {
        reset(Array(ids))
        show.fixtures.removeAll { ids.contains($0.id) }
        for i in show.groups.indices { show.groups[i].fixtureIDs.removeAll(where: ids.contains) }
        show.groups.removeAll { $0.fixtureIDs.isEmpty }
        for i in show.scenes.indices { for id in ids { show.scenes[i].look[id] = nil } }
        for i in show.songs.indices { show.songs[i].grid?.removeFixtures(ids) }
    }

    public mutating func setOverride(universe: Int, channel: Int, value: UInt8?) {
        guard (1...512).contains(channel) else { return }
        overrides[universe, default: [:]][channel] = value
        if overrides[universe]?.isEmpty == true { overrides[universe] = nil }
    }

    public mutating func clearOverrides() { overrides = [:] }

    /// Swaps in another show. The masters stay put, so a blackout stays dark.
    public mutating func replaceShow(_ show: Show) {
        var fresh = ControlState(show: show)
        fresh.master = master
        fresh.blackout = blackout
        self = fresh
    }

    // MARK: Songs

    /// Starts a section's scene, its trick, or both.
    public mutating func play(_ section: SongSection) {
        let scene = show.scenes.first { $0.id == section.sceneID }
        if let scene { recall(scene) }
        if section.followsTune == true, let first = section.kintaColors?.first {
            for f in show.fixtures where value(f.id, Attribute.dimmer.rawValue) > 0 || scene?.look[f.id]?[Attribute.dimmer.rawValue] ?? 0 > 0 { setKinta(f, first) }
        }
        guard let trick = section.trick else { return }
        // The new trick takes over from the last section's, but adds to its own scene's.
        if scene == nil { effects = [] }
        let able = show.fixtures.filter { trick.works(with: $0.profile) }.map(\.id)
        if !able.isEmpty { apply(Effect(kind: trick, fixtureIDs: able, cyclesPerBeat: 0.25)) }
    }

    /// Puts a Mini Kinta on one of its colors. Other lights are left alone.
    mutating func setKinta(_ light: Fixture, _ color: Int) {
        guard light.profile.id == FixtureProfile.miniKinta.id, let channel = light.profile.colorChoices else { return }
        set([light.id], channel.key, to: Double(color) / 255)
    }

    /// Gives a light the look of its block, or turns it off if it has none.
    public mutating func wear(_ look: BlockLook?, on id: UUID) {
        guard let profile = fixture(id)?.profile else { return }
        let place = profile.spinChannel.map { value(id, $0.key) } ?? 0
        reset([id])
        activeSceneID = nil
        set([id], Attribute.dimmer.rawValue, to: look?.level ?? 0)
        guard let look else { return }
        setColor([id], r: look.red, g: look.green, b: look.blue)
        if let first = look.kintaColors?.first, let light = fixture(id) { setKinta(light, first) }
        if look.turnsWithNotes, profile.canTurn, let spin = profile.spinChannel {
            // A new block carries on from where the light was pointing.
            set([id], spin.key, to: FixtureProfile.places.contains(place) ? place : FixtureProfile.middlePlace)
        } else if let spin = profile.spinChannel, let option = spin.options?.first(where: { $0.name == look.spin }) {
            set([id], spin.key, to: option.value)
        }
        // Once per beat, or every other beat in fast songs.
        let onBeat = show.bpm > 150 ? 0.5 : 1.0
        let effect: Effect? = switch look.motion {
        case .steady: nil
        case .beat: Effect(kind: .pulse, fixtureIDs: [id], cyclesPerBeat: onBeat, depth: 0.9, spread: 0)
        case .slow: Effect(kind: .pulse, fixtureIDs: [id], cyclesPerBeat: 0.125, depth: 0.7, spread: 0)
        case .rainbow: Effect(kind: .rainbow, fixtureIDs: [id], cyclesPerBeat: 0.125, spread: 0)
        }
        if let effect, effect.kind.works(with: profile) { effects.append(effect) }
    }

    /// Puts the tricks at an exact place in a song, so they look the same every time it plays.
    public mutating func setTempo(bpm: Double, beats exact: Double) {
        guard bpm.isFinite, exact.isFinite, (20...240).contains(bpm) else { return }
        if abs(show.bpm - bpm) >= 0.05 { show.bpm = bpm }
        if abs(beats - exact) > 0.01 { beats = exact }
    }

    // MARK: Time and output

    /// Makes this moment beat 1, so every effect begins its cycle now.
    public mutating func startOnBeat() { beats = 0 }

    /// Matches the speed and lines up with the nearest beat. Which beat is "1" stays as it was.
    public mutating func follow(bpm: Double, secondsSinceBeat: Double) {
        guard bpm.isFinite, secondsSinceBeat.isFinite, bpm > 0 else { return }
        // Tiny changes are left alone, because each one would save the show again.
        if abs(show.bpm - bpm) >= 0.3 { show.bpm = min(240, max(20, (bpm * 10).rounded() / 10)) }
        let difference = secondsSinceBeat * bpm / 60 - beats
        beats += difference - difference.rounded()
    }

    public mutating func advance(by dt: Double) {
        beats += dt * show.bpm / 60
        for id in Array(fades.keys) {
            for (key, var fade) in fades[id] ?? [:] {
                fade.elapsed += dt
                let t = min(1, fade.elapsed / fade.duration)
                live[id, default: [:]][key] = t >= 1 ? fade.to : fade.from + (fade.to - fade.from) * t
                fades[id]?[key] = t >= 1 ? nil : fade
            }
            if fades[id]?.isEmpty == true { fades[id] = nil }
        }
        for (id, age) in blinks { blinks[id] = age + dt < ShowMaker.shortestChange ? age + dt : nil }
        for (id, var glide) in glides {
            glide.left -= dt
            glides[id] = glide.left > 0 ? glide : nil
            let places = FixtureProfile.places
            guard glide.left > 0, let key = fixture(id)?.profile.spinChannel?.key, fades[id]?[key] == nil,
                  let now = live[id]?[key], places.contains(now) else { continue }
            let step = (places.upperBound - places.lowerBound) * dt / glide.seconds
            let next = now + (glide.isUp ? step : -step)
            if !places.contains(next) { glides[id]?.isUp.toggle() }
            live[id]?[key] = min(places.upperBound, max(places.lowerBound, next))
        }
    }

    /// Turns lights off for a moment, like a strobe. Asking again too soon does nothing, because more than
    /// three flashes a second can be dangerous.
    public mutating func blink(on lights: Set<UUID>) {
        for id in lights where blinks[id] == nil && fixture(id) != nil { blinks[id] = 0 }
    }

    /// How long a glide takes from one end to the other.
    static let glideSeconds = 4.0

    /// Keeps lights that turn with the notes moving in between. They stop by themselves soon after the last call.
    public mutating func glide(on lights: Set<UUID>? = nil, speeds: [UUID: KintaSpeed] = [:]) {
        for f in show.fixtures where lights?.contains(f.id) != false && f.profile.canTurn {
            glides[f.id] = Glide(isUp: glides[f.id]?.isUp ?? true, left: 0.4, seconds: speeds[f.id]?.glide ?? Self.glideSeconds)
        }
    }

    /// A fixture's values with effects applied, before the masters.
    public func resolved(_ fixture: Fixture) -> [String: Double] {
        var v = live[fixture.id] ?? [:]
        for c in fixture.profile.channels where !c.isFine && v[c.key] == nil { v[c.key] = c.defaultValue }
        for effect in effects {
            guard let i = effect.fixtureIDs.firstIndex(of: fixture.id) else { continue }
            applyEffect(effect, index: i, to: &v)
        }
        if let age = blinks[fixture.id], age < Self.blinkSeconds { v[Attribute.dimmer.rawValue] = 0 }
        return v
    }

    private func applyEffect(_ e: Effect, index: Int, to v: inout [String: Double]) {
        let n = Double(e.fixtureIDs.count)
        let cycle = beats * e.cyclesPerBeat
        let raw = cycle - Double(index) / n * e.spread
        let phase = raw - raw.rounded(.down)
        func scaleDimmer(_ factor: Double) {
            let key = Attribute.dimmer.rawValue
            v[key] = (v[key] ?? 0) * (1 - e.depth * (1 - factor))
        }
        switch e.kind {
        case .pulse:
            scaleDimmer(0.5 + 0.5 * cos(2 * .pi * phase))
        case .strobe:
            scaleDimmer(phase < 0.5 ? 1 : 0)
        case .chase:
            scaleDimmer(Int((cycle - cycle.rounded(.down)) * n) == index ? 1 : 0)
        case .rainbow:
            let c = ColorMath.rgb(hue: phase, saturation: 1)
            for (key, target) in [("red", c.r), ("green", c.g), ("blue", c.b)] {
                if let old = v[key] { v[key] = old + (target - old) * e.depth }
            }
        case .circle:
            let angle = 2 * .pi * phase
            for (key, offset) in [("pan", cos(angle)), ("tilt", sin(angle))] {
                if let old = v[key] { v[key] = min(1, max(0, old + offset * e.depth * 0.25)) }
            }
        }
    }

    /// DMX data for every universe in use.
    public func render() -> [Int: [UInt8]] {
        var frames: [Int: [UInt8]] = [:]
        for u in universes { frames[u] = [UInt8](repeating: 0, count: 512) }
        let level = blackout ? 0 : min(1, max(0, master))
        // Overrides on channels that make light obey the masters too.
        var isPatched: [Int: Set<Int>] = [:]

        for f in show.fixtures {
            let v = resolved(f)
            let hasDimmer = f.profile.has(.dimmer)
            let intensity = (v[Attribute.dimmer.rawValue] ?? 0) * level
            let fineKeys = Set(f.profile.channels.filter(\.isFine).map(\.key))
            for (offset, c) in f.profile.channels.enumerated() {
                let channel = f.address + offset
                guard (1...512).contains(channel) else { continue }
                isPatched[f.universe, default: []].insert(channel)
                let makesLight = c.attribute == .dimmer || (c.attribute.isEmitter && !hasDimmer)
                if c.isSwitched {
                    let on = overrides[f.universe]?[channel] == nil ? intensity > 0.02 : level > 0
                    let wanted = overrides[f.universe]?[channel] ?? UInt8((min(1, max(0, v[c.key] ?? 0)) * 255).rounded())
                    frames[f.universe]?[channel - 1] = on ? wanted : 0
                    continue
                }
                if let forced = overrides[f.universe]?[channel] {
                    frames[f.universe]?[channel - 1] = makesLight
                        ? UInt8((Double(forced) * level).rounded()) : forced
                    continue
                }
                var x = v[c.key] ?? 0
                if c.attribute == .dimmer { x = intensity } else if makesLight { x *= intensity }
                x = min(1, max(0, x))
                let byte: UInt8
                if fineKeys.contains(c.key) {
                    let wide = UInt16((x * 65535).rounded())
                    byte = UInt8(c.isFine ? wide & 0xFF : wide >> 8)
                } else {
                    byte = UInt8((x * 255).rounded())
                }
                frames[f.universe]?[channel - 1] = byte
            }
        }
        for (u, channels) in overrides {
            for (channel, forced) in channels where isPatched[u]?.contains(channel) != true {
                // We can't know what an unpatched channel does, but blackout must mean dark.
                frames[u]?[channel - 1] = blackout ? 0 : forced
            }
        }
        return frames
    }
}
