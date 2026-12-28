import Foundation

/// The way a hardware DMX controller sees the lights: 12 "scanners" of 16 channels each.
public enum ScannerDesk {
    public static let scanners = 12
    public static let channels = 16
    public static let universe = 0

    /// Scanner 1 starts at DMX channel 1, scanner 2 at 17, scanner 3 at 33, and so on.
    public static func address(scanner: Int, channel: Int) -> Int { (scanner - 1) * channels + channel }

    /// The chosen scanners as text, to keep them in the app's settings.
    public static func text(for chosen: Set<Int>) -> String { chosen.sorted().map(String.init).joined(separator: ",") }
    public static func scanners(from text: String) -> Set<Int> {
        Set(text.split(separator: ",").compactMap { Int($0) }.filter { (1...scanners).contains($0) })
    }

    /// The light on a DMX channel, and what the channel does.
    public static func patched(_ address: Int, in show: Show) -> (fixture: Fixture, channel: ProfileChannel)? {
        for f in show.fixtures where f.universe == universe && address >= f.address && address <= f.lastAddress {
            return (f, f.profile.channels[address - f.address])
        }
        return nil
    }

    /// The lights on a scanner's channels.
    public static func fixtures(scanner: Int, in show: Show) -> [Fixture] {
        let first = address(scanner: scanner, channel: 1), last = address(scanner: scanner, channel: channels)
        return show.fixtures.filter { $0.universe == universe && $0.address <= last && $0.lastAddress >= first }
    }
}

extension ControlState {
    /// Moves one fader for every chosen scanner. Strobe channels are left alone unless they're allowed.
    public mutating func setFader(_ channel: Int, scanners: Set<Int>, to value: UInt8, allowStrobe: Bool) {
        for scanner in scanners {
            let address = ScannerDesk.address(scanner: scanner, channel: channel)
            if !allowStrobe, ScannerDesk.patched(address, in: show)?.channel.attribute == .strobe { continue }
            setOverride(universe: ScannerDesk.universe, channel: address, value: value)
        }
    }

    /// Lets go of every fader that's on a light, so scenes can move it again.
    public mutating func releaseFaders() {
        for f in show.fixtures {
            for channel in f.address...max(f.address, f.lastAddress) { setOverride(universe: f.universe, channel: channel, value: nil) }
        }
    }

    /// Turns held faders into the lights' own levels, so they can be stored in a scene.
    /// Lights without a held fader keep their fades and tricks.
    public mutating func keepFaders() {
        var full = self
        full.master = 1
        full.blackout = false
        let frames = full.render()
        for f in show.fixtures {
            guard let held = overrides[f.universe], held.keys.contains(where: { $0 >= f.address && $0 <= f.lastAddress }),
                  let frame = frames[f.universe] else { continue }
            func byte(_ offset: Int) -> Double {
                let i = f.address + offset - 1
                return i < frame.count ? Double(frame[i]) : 0
            }
            reset([f.id])
            var isLit = false
            for (offset, c) in f.profile.channels.enumerated() where !c.isFine {
                if byte(offset) > 0 && (c.isSwitched || c.attribute.isEmitter) { isLit = true }
                if let fine = f.profile.channels.firstIndex(where: { $0.key == c.key && $0.isFine }) {
                    set([f.id], c.key, to: (byte(offset) * 256 + byte(fine)) / 65535)
                } else {
                    set([f.id], c.key, to: byte(offset) / 255)
                }
            }
            // The levels are already dimmed if the light has no dimmer of its own.
            if !f.profile.has(.dimmer) { set([f.id], Attribute.dimmer.rawValue, to: isLit ? 1 : 0) }
        }
        releaseFaders()
    }

    /// Stores what the lights are doing, faders included. An index past the end adds a scene.
    public mutating func recordScene(at index: Int) {
        keepFaders()
        var scene = capture(name: "Scene \(show.scenes.count + 1)", fadeSeconds: 1, fixtureIDs: show.fixtures.map(\.id))
        if show.scenes.indices.contains(index) {
            // Songs find a scene by its ID, so an updated one has to keep it.
            let old = show.scenes[index]
            scene.id = old.id
            scene.name = old.name
            scene.fadeSeconds = old.fadeSeconds
            show.scenes[index] = scene
        } else {
            show.scenes.append(scene)
        }
    }

    /// A scene button on the controller. Held faders would cover the scene, so they let go.
    public mutating func pressScene(_ scene: LightScene) {
        releaseFaders()
        recall(scene)
    }
}
