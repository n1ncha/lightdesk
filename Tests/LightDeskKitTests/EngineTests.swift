import XCTest
@testable import LightDeskKit

final class CoreTests: XCTestCase {
    private var random = SystemRandomNumberGenerator()

    let rgbw = FixtureProfile.builtIns[2], dimmer = FixtureProfile.builtIns[0], drgb = FixtureProfile.builtIns[5]
    let head = FixtureProfile.builtIns[9]

    func desk(_ fixtures: Fixture...) -> ControlState {
        var show = Show(); show.fixtures = fixtures
        return ControlState(show: show)
    }

    // MARK: Art-Net

    func testDmxPacketBytes() {
        let p = ArtNet.dmx(universe: 0x1234, sequence: 7, data: [1, 2, 3])
        XCTAssertEqual(p, [0x41, 0x72, 0x74, 0x2D, 0x4E, 0x65, 0x74, 0, 0, 0x50, 0, 14, 7, 0, 0x34, 0x12, 0, 4, 1, 2, 3, 0])
        XCTAssertEqual(ArtNet.dmx(universe: 0, sequence: 1, data: [UInt8](repeating: 9, count: 512)).count, 530)
    }

    func testPollReply() {
        var p = [UInt8](repeating: 0, count: 239)
        p.replaceSubrange(0..<10, with: Array("Art-Net".utf8) + [0, 0, 0x21])
        p[18] = 1; p[19] = 2
        p.replaceSubrange(26..<30, with: Array("Node".utf8))
        p[174] = 0x80; p[175] = 0x40; p[190] = 3; p[191] = 4
        let node = ArtNet.parsePollReply(p, sender: "10.0.0.9")
        XCTAssertEqual(node?.name, "Node")
        XCTAssertEqual(node?.universes, [0x123])
        XCTAssertNil(ArtNet.parsePollReply(ArtNet.poll(), sender: "x"))
        XCTAssertNil(ArtNet.parsePollReply(Array(p.prefix(100)), sender: "x"))
    }

    func testSubnetHosts() {
        let hosts = LocalNetwork.hosts(address: 0xC0A8_0105, mask: 0xFFFF_FF00)
        XCTAssertEqual(hosts.count, 253)
        XCTAssertEqual(hosts.first, "192.168.1.1")
        XCTAssertFalse(hosts.contains("192.168.1.5"))
        XCTAssertEqual(LocalNetwork.hosts(address: 0x0200_0005, mask: 0xFF00_0000).count, 253)
        XCTAssertEqual(LocalNetwork.hosts(address: 1, mask: 0xFFFF_FFFF), [])
    }

    // MARK: Rendering

    func testVirtualDimmerMasterAndBlackout() {
        let f = Fixture(name: "a", profile: rgbw, universe: 2, address: 10)
        var d = desk(f)
        XCTAssertEqual(d.render()[2]?[9], 0)
        d.set([f.id], "dimmer", to: 1)
        d.setColor([f.id], r: 1, g: 0.5, b: 0)
        XCTAssertEqual(Array(d.render()[2]![9..<13]), [255, 128, 0, 0])
        d.master = 0.5
        XCTAssertEqual(d.render()[2]?[9], 128)
        d.blackout = true
        XCTAssertEqual(d.render()[2], [UInt8](repeating: 0, count: 512))
    }

    func testRealDimmerLeavesColorAlone() {
        let f = Fixture(name: "a", profile: drgb)
        var d = desk(f)
        d.set([f.id], "dimmer", to: 0.5)
        XCTAssertEqual(Array(d.render()[0]!.prefix(4)), [128, 255, 255, 255])
    }

    func testSixteenBitPosition() {
        let f = Fixture(name: "h", profile: head)
        var d = desk(f)
        d.set([f.id], "pan", to: 1000.0 / 65535)
        XCTAssertEqual(Array(d.render()[0]!.prefix(2)), [3, 232])
        d.blackout = true
        XCTAssertEqual(d.render()[0]?[2], 128, "blackout must not move heads")
    }

    func testOverrides() {
        let f = Fixture(name: "h", profile: head)
        var d = desk(f)
        d.setOverride(universe: 0, channel: 1, value: 77)    // pan
        d.setOverride(universe: 0, channel: 6, value: 200)   // dimmer
        d.setOverride(universe: 0, channel: 100, value: 50)  // unpatched
        d.setOverride(universe: 5, channel: 512, value: 9)
        d.setOverride(universe: 5, channel: 513, value: 9)
        d.master = 0.5
        var u = d.render()
        XCTAssertEqual([u[0]![0], u[0]![5], u[0]![99], u[5]![511]], [77, 100, 50, 9])
        d.blackout = true
        u = d.render()
        XCTAssertEqual([u[0]![0], u[0]![5], u[0]![99]], [77, 0, 0])
        d.clearOverrides()
        XCTAssertNil(d.render()[5])
    }

    func testFixturePastEndOfUniverseIsSafe() {
        var d = desk(Fixture(name: "a", profile: rgbw, address: 511))
        d.set(d.show.fixtures.map(\.id), "dimmer", to: 1)
        XCTAssertEqual(d.render()[0]?.count, 512)
    }

    // MARK: Scenes

    func testSceneFade() {
        let f = Fixture(name: "a", profile: dimmer)
        var d = desk(f)
        d.set([f.id], "dimmer", to: 1)
        let full = d.capture(name: "full", fadeSeconds: 2, fixtureIDs: [f.id])
        d.set([f.id], "dimmer", to: 0)
        d.recall(full)
        d.advance(by: 1)
        XCTAssertEqual(d.value(f.id, "dimmer"), 0.5, accuracy: 1e-9)
        d.advance(by: 5)
        XCTAssertEqual(d.value(f.id, "dimmer"), 1)
        XCTAssertFalse(d.isFading)
    }

    func testTouchingAFaderCancelsItsFade() {
        let f = Fixture(name: "a", profile: dimmer)
        var d = desk(f)
        d.recall(LightScene(name: "s", fadeSeconds: 2, look: [f.id: ["dimmer": 1]]))
        d.set([f.id], "dimmer", to: 0.2)
        d.advance(by: 1)
        XCTAssertEqual(d.value(f.id, "dimmer"), 0.2)
    }

    func testDarkFixturePresetsColorAndDyingFixtureKeepsIt() {
        let f = Fixture(name: "a", profile: rgbw)
        var d = desk(f)
        d.recall(LightScene(name: "red", fadeSeconds: 2, look: [f.id: ["dimmer": 1, "red": 1, "green": 0, "blue": 0]]))
        XCTAssertEqual(d.value(f.id, "green"), 0)
        d.advance(by: 3)
        d.recall(LightScene(name: "out", fadeSeconds: 2, look: [f.id: ["dimmer": 0, "red": 0, "green": 0, "blue": 1]]))
        d.advance(by: 1)
        XCTAssertEqual(Array(d.render()[0]!.prefix(3)), [128, 0, 0])
    }

    func testPartialSceneLeavesOthersAlone() {
        let a = Fixture(name: "a", profile: dimmer), b = Fixture(name: "b", profile: dimmer, address: 2)
        var d = desk(a, b)
        d.set([a.id, b.id], "dimmer", to: 0.4)
        d.apply(Effect(kind: .pulse, fixtureIDs: [a.id, b.id]))
        d.recall(LightScene(name: "s", fadeSeconds: 0, look: [a.id: ["dimmer": 1]]))
        XCTAssertEqual(d.value(b.id, "dimmer"), 0.4)
        XCTAssertEqual(d.effects.map(\.fixtureIDs), [[b.id]])
    }

    func testStepWraps() {
        var d = desk()
        d.show.scenes = ["1", "2", "3"].map { LightScene(name: $0, fadeSeconds: 0, look: [:]) }
        var seen: [String] = []
        for move in [1, 1, 1, 1, -1] {
            d.step(by: move)
            seen.append(d.show.scenes.first { $0.id == d.activeSceneID }!.name)
        }
        XCTAssertEqual(seen, ["1", "2", "3", "1", "3"])
    }

    // MARK: Beat and backup

    func testStartOnBeatRestartsEffects() {
        let a = Fixture(name: "a", profile: dimmer), b = Fixture(name: "b", profile: dimmer, address: 2)
        var d = desk(a, b)
        d.set([a.id, b.id], "dimmer", to: 1)
        d.apply(Effect(kind: .chase, fixtureIDs: [a.id, b.id], cyclesPerBeat: 0.5))
        d.advance(by: 0.7)   // 1.4 beats at 120 BPM: the second light
        XCTAssertEqual(Array(d.render()[0]!.prefix(2)), [0, 255])
        d.startOnBeat()
        XCTAssertEqual(Array(d.render()[0]!.prefix(2)), [255, 0])
        d.advance(by: 0.49); XCTAssertEqual(d.render()[0]?[0], 255)
        d.advance(by: 0.02); XCTAssertEqual(d.render()[0]?[0], 0, "changes on the next beat")
    }

    func testBackupRestoresEverything() throws {
        let k = Fixture(name: "k", profile: .miniKinta), u = Fixture(name: "u", profile: .ukingPar, address: 17)
        var d = desk(k, u)
        d.set([k.id, u.id], "dimmer", to: 1)
        d.apply(Effect(kind: .rainbow, fixtureIDs: [u.id]))
        d.show.scenes = [d.capture(name: "Finale", fadeSeconds: 0.5, fixtureIDs: [k.id, u.id])]
        d.show.groups = [FixtureGroup(name: "g", fixtureIDs: [u.id])]
        d.show.outputs = [OutputTarget(name: "n", host: "10.0.0.2")]
        d.show.bpm = 97
        let restored = try Show(backup: d.show.backupData())
        XCTAssertEqual(restored, d.show)

        var other = desk(Fixture(name: "old", profile: dimmer))
        other.blackout = true
        other.setOverride(universe: 0, channel: 9, value: 5)
        other.replaceShow(restored)
        XCTAssertEqual(other.show, d.show)
        XCTAssertTrue(other.blackout && other.overrides.isEmpty && other.effects.isEmpty)
        other.blackout = false
        other.step(by: 1); other.advance(by: 1)
        XCTAssertEqual(other.render()[0]?[16], 255)
    }

    func testBadBackupsAreRefused() throws {
        XCTAssertThrowsError(try Show(backup: Data("{}".utf8)))
        XCTAssertThrowsError(try Show(backup: Data("not json".utf8)))
        var show = Show(); show.fixtures = [Fixture(name: "a", profile: dimmer, universe: 99999)]
        XCTAssertThrowsError(try Show(backup: show.backupData()))
        show.fixtures[0].universe = 0; show.bpm = 1e300
        XCTAssertThrowsError(try Show(backup: show.backupData()))
    }

    // MARK: Songs

    func testFindsVideoInLinks() {
        for link in ["https://www.youtube.com/watch?v=abc_DEF-123&t=10s", "youtu.be/abc_DEF-123?si=xyz", " abc_DEF-123\n",
                     "https://m.youtube.com/watch?app=desktop&v=abc_DEF-123", "https://youtube.com/shorts/abc_DEF-123",
                     "https://music.youtube.com/watch?v=abc_DEF-123&list=PL1", "https://www.youtube.com/live/abc_DEF-123?si=1"] {
            XCTAssertEqual(Song.videoID(from: link), "abc_DEF-123", link)
        }
        for bad in ["", "hello", "https://example.com/watch?v=abc_DEF-123", "https://notyoutube.com/watch?v=abc_DEF-123",
                    "https://youtu.be/\"+alert(1)", "https://www.youtube.com/playlist?list=PL1", "éééééé"] {
            XCTAssertNil(Song.videoID(from: bad), bad)
        }
    }

    func testSectionsStayInOrder() {
        var song = Song(title: "s", videoID: "abc_DEF-123", sections: [SongSection(name: "b", start: 10), SongSection(name: "a", start: 0)])
        song.add(SongSection(name: "c", start: 5))
        XCTAssertEqual(song.sections.map(\.name), ["a", "c", "b"])
        XCTAssertEqual(song.section(at: 4.99)?.name, "a")
        XCTAssertEqual(song.section(at: 5)?.name, "c")
        XCTAssertNil(song.section(at: -1))
        song.change(song.sections[1].id) { $0.start = 20 }
        XCTAssertEqual(song.section(at: 99)?.name, "c")
        song.change(song.sections[0].id) { $0.start = -3 }
        XCTAssertEqual(song.sections[0].start, 0)
    }

    func testSectionPlaysSceneAndTrick() {
        let k = Fixture(name: "k", profile: .miniKinta), u = Fixture(name: "u", profile: .ukingPar, address: 17)
        var d = desk(k, u)
        d.set([k.id, u.id], "dimmer", to: 1)
        d.apply(Effect(kind: .pulse, fixtureIDs: [u.id]))
        let scene = d.capture(name: "A", fadeSeconds: 0, fixtureIDs: [k.id, u.id])
        d.show.scenes = [scene]
        d.reset([k.id, u.id])
        d.play(SongSection(name: "1", start: 0, sceneID: scene.id, trick: .rainbow))
        XCTAssertEqual(d.value(u.id, "dimmer"), 1)
        XCTAssertEqual(d.effects.map(\.kind), [.pulse, .rainbow])
        XCTAssertEqual(d.effects.last?.fixtureIDs, [u.id], "the Kinta can't do Rainbow")
        d.play(SongSection(name: "2", start: 1, trick: .chase))
        XCTAssertEqual(d.effects.map(\.kind), [.chase])
        d.play(SongSection(name: "3", start: 2)); XCTAssertEqual(d.effects.map(\.kind), [.chase])
        d.play(SongSection(name: "4", start: 3, sceneID: UUID())); XCTAssertEqual(d.value(u.id, "dimmer"), 1)
    }

    func testClockIsSmoothWithUnevenLateReports() {
        var clock = SongClock(), last = 0.0
        clock.report(time: 0, isPlaying: true, at: 100)
        for i in 1...300 {
            let real = Double(i) * 0.1
            // The video's own time only moves four times a second.
            clock.report(time: (real * 4).rounded(.down) / 4, isPlaying: true, at: 100 + real + Double(i * 7 % 5) * 0.004)
            let here = clock.position(at: 100 + real + 0.02)
            XCTAssertGreaterThanOrEqual(here, last - 0.03)
            if i > 30 { XCTAssertEqual(here, real, accuracy: 0.15) }
            last = here
        }
        clock.report(time: 90, isPlaying: true, at: 131)
        XCTAssertEqual(clock.position(at: 131.1), 90.1, accuracy: 0.001, "a jump is followed at once")
        XCTAssertEqual(clock.position(at: 130.8), 89.8, accuracy: 0.001, "a moment ago")
        XCTAssertEqual(clock.position(at: 160), 90.6, accuracy: 0.001, "stops when the video is stuck")
        clock.report(time: 95, isPlaying: false, at: 170)
        XCTAssertEqual(clock.position(at: 200), 95)
    }

    func testSongLearnsExactSpeed() throws {
        var song = Song(title: "s", videoID: "abc_DEF-123")
        XCTAssertNil(song.beats(at: 1))
        for i in 0..<400 {   // Heard with small errors, at a real speed of 123.4 BPM
            song.learn(bpm: 123.4 + Double(i % 7 - 3) * 0.1, beatAt: 2 + Double(i) * 60 / 123.4 + Double(i % 5 - 2) * 0.01)
        }
        XCTAssertEqual(try XCTUnwrap(song.bpm), 123.4, accuracy: 0.05)
        let beats = try XCTUnwrap(song.beats(at: 2 + 380 * 60 / 123.4))
        XCTAssertEqual(beats, 380, accuracy: 0.15)
        var d = desk(); d.setTempo(bpm: song.bpm!, beats: beats)
        XCTAssertEqual(d.beats, beats); XCTAssertEqual(d.show.bpm, song.bpm)
        d.setTempo(bpm: .nan, beats: 3); XCTAssertEqual(d.beats, beats)
    }

    func testOldFilesWithoutSongsStillOpen() throws {
        var show = Show(); show.bpm = 99
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: show.backupData()) as? [String: Any])
        fields["songs"] = nil
        let old = try JSONSerialization.data(withJSONObject: fields)
        XCTAssertEqual(try Show(backup: old), show)
        show.songs = [Song(title: "s", videoID: "abc_DEF-123", sections: [SongSection(name: "a", start: 1, trick: .chase)])]
        XCTAssertEqual(try Show(backup: show.backupData()), show)
        show.songs[0].videoID = "\"+alert(1)+"
        XCTAssertThrowsError(try Show(backup: show.backupData()))
    }

    func testMeasuresWholeFileExactly() throws {
        var meter = BeatMeter(sampleRate: 16000)
        meter.process([Float](repeating: 0, count: 16000) + drums(bpm: 123.4, seconds: 60))   // Starts after 1 s
        let found = try XCTUnwrap(meter.result())
        XCTAssertEqual(found.bpm, 123.4, accuracy: 0.05)
        var song = Song(title: "s", audioFile: "a.mp3")
        song.setMeasured(bpm: found.bpm, firstBeat: found.firstBeat)
        let last = try XCTUnwrap(song.beats(at: 1 + 120 * 60 / 123.4))
        XCTAssertEqual(last, last.rounded(), accuracy: 0.08, "still on the beat a minute later")
        song.learn(bpm: 90, beatAt: 3); XCTAssertEqual(song.bpm, found.bpm)
        song.setOne(at: 1 + 8 * 60 / 123.4 + 0.1, bpm: 1)   // A finger 0.1 s late
        XCTAssertEqual(try XCTUnwrap(song.beatOne), 1 + 8 * 60 / 123.4, accuracy: 0.03)
        song.scale(0.5); XCTAssertEqual(try XCTUnwrap(song.bpm), 61.7, accuracy: 0.03)
        XCTAssertFalse(song.canScale(0.5))
        song.setTapped(bpm: 100, at: 5); song.setOne(at: 5.2, bpm: 1); XCTAssertEqual(song.beatOne, 5.2)
        XCTAssertNil(BeatMeter(sampleRate: 16000).result())

        var changing = BeatMeter(sampleRate: 16000)
        for bpm in [118.0, 120, 122, 119] { changing.process(drums(bpm: bpm, seconds: 15)) }
        XCTAssertNil(changing.result(), "no single speed fits")
    }

    func testLibrarySongsAreCheckedInBackups() throws {
        var show = Show()
        XCTAssertEqual(LibraryItem(id: "5", storeID: "0"), LibraryItem(id: "5"))
        XCTAssertNil(LibraryItem(id: "5", storeID: "").storeID)
        for (id, ok) in [("18446744073709551615", true), ("x", false), ("", false), ("-1", false)] {
            show.songs = [Song(title: "s", libraryItem: LibraryItem(id: id, storeID: "1440857781"))]
            XCTAssertEqual((try? Show(backup: show.backupData())) == show, ok, id)
        }
        show.songs = [Song(title: "s", audioFile: "a.mp3", libraryItem: LibraryItem(id: "5"))]
        XCTAssertThrowsError(try Show(backup: show.backupData()))
        var song = Song(title: "s", libraryItem: LibraryItem(id: "5"), bpm: 101)
        XCTAssertNil(song.beats(at: 3), "no beat until 1 is known")
        song.setOne(at: 3, bpm: 60); XCTAssertEqual(song.bpm, 101); XCTAssertEqual(song.beats(at: 3), 0)
    }

    func testSongFilesAreCheckedInBackups() throws {
        var show = Show()
        for (video, file, ok) in [(nil, "A-1.mp3", true), (nil, "../x", false), (nil, "..", false), (nil, "a/b", false),
                                  (nil, nil, false), ("abc_DEF-123", "a.mp3", false), ("abc_DEF-123", nil, true)] as [(String?, String?, Bool)] {
            show.songs = [Song(title: "s", videoID: video, audioFile: file)]
            XCTAssertEqual((try? Show(backup: show.backupData())) == show, ok, "\(video ?? "-") \(file ?? "-")")
        }
    }

    /// Chords and a slow tune, with drums and bass in some parts.
    private func band(_ form: [(level: Int, bars: Int)]) -> (sound: [Float], notes: [Double]) {
        let rate = 12000.0
        let total = Double(form.map(\.bars).reduce(0, +)) * 2
        var out = [Float](repeating: 0, count: Int((total + 1) * rate)), notes: [Double] = []
        let loud = drums(bpm: 120, seconds: total, rate: rate)
        var bar = 0
        for (level, bars) in form {
            for b in bar..<(bar + bars) {
                for (n, at) in [0.0, 0.5, 1.5].enumerated() {
                    let start = Double(b) * 2 + at, hertz = [440.0, 660, 550, 880][(b + n) % 4]
                    notes.append(start)
                    for i in 0..<Int(0.48 * rate) {
                        let t = Double(i) / rate, j = Int(start * rate) + i
                        out[j] += Float((sin(2 * .pi * hertz * t) + 0.4 * sin(4 * .pi * hertz * t)) * 0.06 * min(1, t * 100))
                    }
                }
                if level > 0 { for j in Int(Double(b) * 2 * rate)..<Int(Double(b + 1) * 2 * rate) { out[j] += loud[j] * (level == 2 ? 3 : 0.8) } }
            }
            bar += bars
        }
        return (out, notes)
    }

    func testHearsPartsAndTune() throws {
        let song = band([(0, 6), (1, 8), (2, 8), (0, 6), (2, 8)])
        var recorder = SongRecorder(sampleRate: 12000); recorder.add(song.sound)
        let a = try XCTUnwrap(SongAnalysis(recorder, beat: (120, 0)))
        XCTAssertEqual(a.parts.count, 5)
        for (part, want) in zip(a.parts, [0.0, 12, 28, 44, 56]) { XCTAssertEqual(part.start, want, accuracy: 0.51) }
        XCTAssertEqual(a.parts.first?.level, .quiet); XCTAssertEqual(a.parts.last?.level, .big)
        XCTAssertEqual(a.end, 72, accuracy: 1)
        let right = a.notes.filter { n in song.notes.contains { abs($0 - n.time) < 0.08 } }.count
        XCTAssertGreaterThan(Double(right) / Double(a.notes.count), 0.7)
        XCTAssertGreaterThan(a.notes.count, song.notes.count / 2)
        for (x, y) in zip(a.notes, a.notes.dropFirst()) { XCTAssertGreaterThanOrEqual(y.time - x.time, ShowMaker.shortestChange - 0.001) }
        let later = a.moved(by: 2)
        XCTAssertEqual(later.parts[0].start, 0); XCTAssertEqual(later.parts[1].start, a.parts[1].start + 2)
        var silent = SongRecorder(sampleRate: 48000); silent.add([Float](repeating: 0, count: 48000 * 30))
        XCTAssertNil(SongAnalysis(silent, beat: nil))
        XCTAssertNil(SongAnalysis(SongRecorder(sampleRate: 48000), beat: nil))
    }

    func testShowGivesBeatToParsAndTuneToKinta() throws {
        let k = Fixture(name: "k", profile: .miniKinta)
        let l = Fixture(name: "l", profile: .ukingPar, address: 17), r = Fixture(name: "r", profile: .ukingPar, address: 33)
        var d = desk(k, l, r)
        let levels: [SongAnalysis.Level] = [.quiet, .steady, .big, .steady, .big]
        let a = SongAnalysis(parts: levels.enumerated().map { .init(start: Double($0.offset) * 10, level: $0.element) },
                             notes: [.init(time: 12, pitch: 0), .init(time: 13, pitch: 1)], end: 50)
        for idea in 0..<ShowMaker.ideaCount {
            for bpm in [70.0, 120, 200] {
                let made = ShowMaker.make(a, title: "Song", bpm: bpm, show: d.show, idea: idea, random: &random)
                XCTAssertEqual(made.sections.map(\.name), ["Intro", "Verse", "Chorus", "Verse", "Chorus", "End"])
                XCTAssertEqual(Set(made.scenes.map(\.name)).count, made.scenes.count)
                for scene in made.scenes {
                    for e in scene.effects {
                        XCTAssertFalse(e.fixtureIDs.contains(k.id), "the pars keep the beat")
                        let changes = e.cyclesPerBeat * bpm / 60 * (e.kind == .chase ? Double(e.fixtureIDs.count) : 1)
                        XCTAssertLessThan(changes, 2.8, "never flashes quickly")
                    }
                }
                d.show.scenes = made.scenes
                d.play(made.sections[2]); d.setTempo(bpm: bpm, beats: 0.1)
                XCTAssertGreaterThan(d.render()[0]![0], 0, "Kinta on"); XCTAssertEqual(d.render()[0]![1], 0, "no strobe")
                XCTAssertGreaterThan(d.render()[0]![16], 0); XCTAssertEqual(d.render()[0]![32], 0, "pars take turns")
                d.play(made.sections[5]); d.advance(by: 0.1); for _ in 0..<30 { d.advance(by: 0.1) }
                XCTAssertEqual([0, 16, 32].map { d.render()[0]![$0] }, [0, 0, 0], "ends in the dark")
            }
        }
        d.show(note: 1); XCTAssertEqual(d.render()[0]![0], 0, "a dark Kinta stays dark")
        d.set([k.id], "dimmer", to: 1)
        d.set([k.id], "colorWheel", to: 13.0 / 255); d.show(note: 0); let low = d.render()[0]![0]; XCTAssertEqual(low, 43, "blue")
        d.show(note: 0); XCTAssertNotEqual(d.render()[0]![0], low, "a repeated note still shows")
        let colors = stride(from: 0.0, through: 1, by: 0.01).map { p -> UInt8 in d.set([k.id], "colorWheel", to: 243.0 / 255); d.show(note: p); return d.render()[0]![0] }
        XCTAssertEqual(Set(colors).count, 7); XCTAssertEqual(colors.filter { $0 == 28 }.count, 25, "a quarter of the notes are green")
        XCTAssertEqual(a.note(after: 11, upTo: 12)?.time, 12); XCTAssertNil(a.note(after: 12, upTo: 12.9))
        XCTAssertTrue(ShowMaker.make(a, title: "", bpm: 120, show: Show(), idea: -1, random: &random).scenes.allSatisfy { $0.look.isEmpty })
    }

    func testNewBeatKeepsEarlierChoices() throws {
        var song = Song(title: "s", videoID: "abc_DEF-123")
        song.setTapped(bpm: 60, at: 4.05)
        song.takeBeat(bpm: 120.2, firstBeat: 0)
        XCTAssertEqual(try XCTUnwrap(song.bpm), 60.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(song.beatOne), 4 * 60 / 60.1, accuracy: 0.001)
    }

    // MARK: Keeping things safe

    func testDeletedSongsComeBack() throws {
        let k = Fixture(name: "k", profile: .miniKinta), gone = UUID()
        var show = Show(); show.fixtures = [k]
        let own = LightScene(name: "own", fadeSeconds: 0, look: [:]), made = LightScene(name: "made", fadeSeconds: 0, look: [:])
        let look = BlockLook(name: "x", red: 1, green: 0, blue: 0); show.looks.append(look); show.scenes = [own, made]
        var song = Song(title: "a", audioFile: "a.mp3"); song.madeSceneIDs = [made.id]; song.grid = SongGrid()
        song.grid?.paint(look.id, on: k.id, from: 0, to: 5)
        let before = song
        song.grid?.paint(look.id, on: gone, from: 0, to: 5)
        show.songs = [song, Song(title: "b", videoID: "abc_DEF-123")]
        XCTAssertEqual(show.deleteSong(song.id), [], "its file is kept"); XCTAssertEqual(show.songs.map(\.title), ["b"]); XCTAssertEqual(show.scenes, [own])
        show.looks.removeAll { $0.id == look.id }
        XCTAssertEqual(try Show(backup: show.backupData()).deletedSongs.map(\.song), show.deletedSongs.map(\.song))
        show.bringBackSong(song.id)
        XCTAssertEqual(show.songs.last, before, "blocks for a light that's gone are left out"); XCTAssertEqual(show.scenes, [own, made]); XCTAssertTrue(show.looks.contains(look)); XCTAssertTrue(show.deletedSongs.isEmpty)
        _ = show.deleteSong(song.id)
        var files: [String] = []
        for i in 0..<Show.mostDeleted { let s = Song(title: "\(i)", videoID: "abc_DEF-123"); show.songs.append(s); files += show.deleteSong(s.id) }
        XCTAssertEqual(files, ["a.mp3"], "only once it's too old to come back"); XCTAssertEqual(show.deletedSongs.count, Show.mostDeleted)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: show.backupData()) as? [String: Any]); old["deletedSongs"] = nil
        XCTAssertTrue(try Show(backup: JSONSerialization.data(withJSONObject: old)).deletedSongs.isEmpty, "files from older versions open")
    }

    func testAutomaticBackups() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backups = AutoBackups(folder: folder)
        XCTAssertFalse(backups.add(Show()), "an empty show isn't worth keeping"); XCTAssertTrue(backups.all().isEmpty)
        var show = Show(); let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 12))!
        for day in 0..<30 { for n in 0..<10 {
            show.songs = [Song(title: "\(day)/\(n)", videoID: "abc_DEF-123")]
            XCTAssertTrue(backups.add(show, at: Calendar.current.date(byAdding: .day, value: day, to: noon)!.addingTimeInterval(Double(n) * 600)))
        } }
        XCTAssertFalse(backups.add(show), "nothing changed")
        let titles = try backups.all().map { try Show(backup: Data(contentsOf: $0.url)).songs[0].title }
        XCTAssertEqual(Array(titles.prefix(8)), ["29/9", "29/8", "29/7", "29/6", "29/5", "29/4", "28/9", "27/9"])
        XCTAssertEqual(titles.count, 19); XCTAssertEqual(titles.last, "16/9")
    }

    // MARK: Scanners

    func testScannerDesk() {
        XCTAssertEqual([1, 2, 3, 12].map { ScannerDesk.address(scanner: $0, channel: 1) }, [1, 17, 33, 177])
        XCTAssertEqual(ScannerDesk.address(scanner: 12, channel: 16), 192)
        for chosen: Set<Int> in [[], [1], [3, 2, 12]] { XCTAssertEqual(ScannerDesk.scanners(from: ScannerDesk.text(for: chosen)), chosen) }
        XCTAssertEqual(ScannerDesk.scanners(from: "2,x,99,0"), [2])
        var show = Show()
        let kinta = Fixture(name: "Kinta", profile: .miniKinta, address: 1)
        let left = Fixture(name: "Left", profile: .ukingPar, address: 17), right = Fixture(name: "Right", profile: .ukingPar, address: 33)
        let mover = Fixture(name: "Mover", profile: FixtureProfile.builtIns[9], address: 60), rgb = Fixture(name: "RGB", profile: FixtureProfile.builtIns[1], address: 100)
        show.fixtures = [kinta, left, right, mover, rgb]
        XCTAssertEqual(ScannerDesk.fixtures(scanner: 2, in: show).map(\.name), ["Left"])
        XCTAssertEqual(ScannerDesk.fixtures(scanner: 5, in: show).map(\.name), ["Mover"], "one that runs over from scanner 4")
        XCTAssertTrue(ScannerDesk.fixtures(scanner: 9, in: show).isEmpty)
        var s = ControlState(show: show)
        s.setFader(1, scanners: [2, 3], to: 200, allowStrobe: false); s.setFader(2, scanners: [2, 3], to: 90, allowStrobe: false)
        s.setFader(2, scanners: [1, 2], to: 91, allowStrobe: false)
        XCTAssertEqual(s.overrides[0]?[17], 200); XCTAssertEqual(s.overrides[0]?[33], 200); XCTAssertEqual(s.overrides[0]?[18], 91)
        XCTAssertNil(s.overrides[0]?[2], "the Kinta's strobe is left alone"); XCTAssertEqual(s.overrides[0]?[34], 90)
        s.setFader(2, scanners: [1], to: 5, allowStrobe: true); XCTAssertEqual(s.overrides[0]?[2], 5); s.setOverride(universe: 0, channel: 2, value: nil)
        s.setFader(1, scanners: [1], to: 28, allowStrobe: false); s.setFader(3, scanners: [1], to: 140, allowStrobe: false)
        for (c, v) in [(60, 77), (61, 33), (65, 255), (100, 12), (101, 0), (102, 250), (180, 9)] { s.setOverride(universe: 0, channel: c, value: UInt8(v)) }
        let before = s.render()
        s.master = 0.5; s.blackout = true
        s.recordScene(at: 0)
        s.master = 1; s.blackout = false
        XCTAssertEqual(s.render(), before, "recording changes nothing you can see")
        XCTAssertEqual(s.overrides, [0: [180: 9]], "only a channel without a light is still held")
        XCTAssertEqual(s.show.scenes.count, 1)
        s.reset(show.fixtures.map(\.id)); XCTAssertNotEqual(s.render(), before)
        s.setFader(1, scanners: [2], to: 3, allowStrobe: false)
        s.show.scenes[0].fadeSeconds = 0; s.show.scenes[0].name = "Mine"
        let id = s.show.scenes[0].id
        s.pressScene(s.show.scenes[0]); XCTAssertEqual(s.render(), before, "the scene brings it back, over held faders")
        s.apply(Effect(kind: .pulse, fixtureIDs: [left.id, right.id])); s.setFader(3, scanners: [2], to: 255, allowStrobe: false)
        s.recordScene(at: 0)
        XCTAssertEqual(s.show.scenes.count, 1); XCTAssertEqual(s.show.scenes[0].id, id); XCTAssertEqual(s.show.scenes[0].name, "Mine")
        XCTAssertEqual(s.show.scenes[0].effects.first?.fixtureIDs, [right.id], "a light nobody touched keeps its trick")
        XCTAssertEqual(s.show.scenes[0].look[left.id]?["green"], 1)
        s.recordScene(at: 1); XCTAssertEqual(s.show.scenes.count, 2)
    }

    // MARK: Performing

    func testRecordingOverALoop() {
        var song = Song(title: "s", videoID: "abc_DEF-123"); song.setTapped(bpm: 120, at: 0)
        let a = UUID(), b = UUID(), red = UUID(), blue = UUID()
        var g = SongGrid(); g.paint(blue, on: a, from: 0, to: 30)
        var r = LoopRecorder(ruler: GridRuler(song), from: 10, to: 14, snap: 0.5)
        func spans(_ id: UUID) -> [[Double]] { g.blocks.filter { $0.fixtureID == a && $0.lookID == id }.map { [$0.start, $0.end] }.sorted { $0[0] < $1[0] } }
        XCTAssertFalse(r.play([a: .look(red)], at: 10.56, on: &g)); XCTAssertTrue(r.play([:], at: 11.05, on: &g))
        XCTAssertEqual(spans(red), [[10.5, 11]], "snaps to the beat"); XCTAssertEqual(spans(blue), [[0, 10.5], [11, 30]], "the rest stays")
        _ = r.play([a: .off], at: 12, on: &g); _ = r.play([:], at: 12.5, on: &g); XCTAssertNil(g.looks(at: 12.2)[a], "off is played too")
        _ = r.play([b: .look(red)], at: 13, on: &g); XCTAssertTrue(r.wrap(on: &g)); XCTAssertEqual(g.looks(at: 13.9)[b], red); XCTAssertNil(g.looks(at: 14.1)[b])
        _ = r.play([:], at: 11, on: &g); XCTAssertEqual(g.looks(at: 10.1)[b], red, "a held pad goes around"); XCTAssertNil(g.looks(at: 11.2)[b])
        _ = r.play([a: .look(red)], at: 13.95, on: &g); _ = r.play([:], at: 13.99, on: &g); XCTAssertEqual(g.looks(at: 10.1)[a], red, "early for beat 1")
        XCTAssertEqual(g.looks(at: 14.5)[a], blue)
        let before = g
        _ = r.play([a: .look(red)], at: 9, on: &g); _ = r.play([:], at: 9.4, on: &g); XCTAssertEqual(g, before, "the count-in isn't recorded")
        _ = r.play([a: .look(red)], at: 13.95, on: &g); _ = r.wrap(on: &g); _ = r.play([:], at: 10.3, on: &g); XCTAssertEqual(g.looks(at: 13.9)[a], before.looks(at: 13.9)[a])
        var free = LoopRecorder(ruler: GridRuler(song), from: 0, to: 100, snap: nil)
        _ = free.play([b: .look(blue)], at: 50.03, on: &g); _ = free.play([:], at: 50.05, on: &g); XCTAssertEqual(g.looks(at: 50.15)[b], blue); XCTAssertNil(g.looks(at: 50.2)[b])
        var other = SongGrid(); other.paint(blue, on: b, from: 8, to: 12)
        var mixed = g; mixed.copyStretch(from: 10, to: 14, of: other)
        XCTAssertNil(mixed.looks(at: 11)[a]); XCTAssertEqual(mixed.looks(at: 11)[b], blue); XCTAssertNil(mixed.looks(at: 9)[b]); XCTAssertEqual(mixed.looks(at: 20)[a], blue)
    }

    // MARK: Speaker delay

    private func clicksHeard(late: Double, loud: Float, noise: Float, music: Float, missing: Int = 0) -> SongRecorder {
        let wave = SyncSound.measuringWave(), rate = 48000.0
        let source = stride(from: 44, to: wave.count - 1, by: 2).map { Float(Int16(bitPattern: UInt16(wave[$0]) | UInt16(wave[$0 + 1]) << 8)) / 32768 }
        let tune = drums(bpm: 113, seconds: 13, rate: rate)
        var sound = [Float](repeating: 0, count: Int(rate * 12.8)), seed: UInt32 = 7
        for i in sound.indices {
            // The player began 0.4 s into the recording. Echoes follow each click.
            for (after, part) in [(0.0, Float(1)), (0.011, 0.5), (0.037, 0.35), (0.09, 0.15)] {
                let t = Double(i) / rate - 0.4 - late - after, n = Int(t * 22050)
                if t >= (missing > 0 ? 3 : 0), n < source.count { sound[i] += source[n] * loud * part }
            }
            seed = seed &* 1_664_525 &+ 1_013_904_223
            sound[i] += (Float(seed >> 8) / 8_388_608 - 1) * noise + tune[i] * music
        }
        var r = SongRecorder(sampleRate: rate); r.add(sound); return r
    }

    func testMeasuresSpeakerDelay() throws {
        for late in [0.0, 0.03, 0.18, 0.47, 1.23, 2.1, 2.9] {
            XCTAssertEqual(try XCTUnwrap(SyncSound.delay(in: clicksHeard(late: late, loud: 0.05, noise: 0.004, music: 0), soundStart: 0.4)), late, accuracy: 0.012)
        }
        XCTAssertEqual(try XCTUnwrap(SyncSound.delay(in: clicksHeard(late: 0.31, loud: 0.02, noise: 0.01, music: 0.03), soundStart: 0.4)), 0.31, accuracy: 0.015, "noisy room")
        XCTAssertEqual(try XCTUnwrap(SyncSound.delay(in: clicksHeard(late: 0.31, loud: 0.05, noise: 0.004, music: 0, missing: 1), soundStart: 0.4)), 0.31, accuracy: 0.015, "a sleepy speaker misses the start")
        XCTAssertNil(SyncSound.delay(in: clicksHeard(late: 0.3, loud: 0, noise: 0.01, music: 0), soundStart: 0.4), "only noise")
        XCTAssertNil(SyncSound.delay(in: clicksHeard(late: 0.3, loud: 0, noise: 0.002, music: 0.3), soundStart: 0.4), "only music")
        XCTAssertNil(SyncSound.delay(in: SongRecorder(sampleRate: 48000), soundStart: 0))
    }

    func testMovesAShowIntoTime() {
        var song = Song(title: "s", videoID: "abc_DEF-123"); song.setTapped(bpm: 120, at: 4)
        song.replaceSections([SongSection(name: "a", start: 0), SongSection(name: "b", start: 10)])
        XCTAssertEqual(song.showError(delay: 0.5), 0, "nothing was heard yet")
        song.analysis = SongAnalysis(parts: [.init(start: 0, level: .quiet), .init(start: 10, level: .big)], notes: [.init(time: 3, pitch: 0)], end: 20)
        let id = UUID(), look = UUID()
        var g = SongGrid(); g.paint(look, on: id, from: 0, to: 10); g.paint(look, on: id, from: 10, to: 12); song.grid = g
        song.correctShow(delay: 0.5)
        XCTAssertEqual(song.sections.map(\.start), [0, 9.5]); XCTAssertEqual(song.beatOne, 3.5); XCTAssertEqual(song.analysis?.notes[0].time, 2.5)
        XCTAssertEqual(song.grid?.blocks.map { [$0.start, $0.end] }, [[0, 9.5], [9.5, 11.5]])
        let once = song; song.correctShow(delay: 0.5); XCTAssertEqual(song, once, "only once")
    }

    // MARK: Grid

    func testDrawingBlocks() {
        let a = UUID(), b = UUID(), red = UUID(), blue = UUID()
        var g = SongGrid()
        g.paint(red, on: a, from: 0, to: 8); g.paint(blue, on: a, from: 2, to: 4)
        XCTAssertEqual([1.0, 2, 3.9, 4, 7.9, 8].map { g.looks(at: $0)[a] }, [red, blue, blue, red, red, nil])
        XCTAssertNil(g.looks(at: 1)[b], "other lights are off")
        g.erase(a, from: 1, to: 5)
        XCTAssertEqual(g.blocks.map { [$0.start, $0.end] }, [[0, 1], [5, 8]]); XCTAssertEqual(Set(g.blocks.map(\.id)).count, 2)
        g.paint(blue, on: b, from: 9, to: 20)
        g.repeatStretch(from: 0, to: 8)
        XCTAssertEqual([8.5, 10, 14, 15.9].map { g.looks(at: $0)[a] }, [red, nil, red, red])
        XCTAssertNil(g.looks(at: 10)[b], "the copy replaces what was there"); XCTAssertEqual(g.looks(at: 17)[b], blue)
        g.erase(b, from: 16.05, to: 30); XCTAssertNil(g.looks(at: 16.01)[b], "no slivers")
        g.removeLook(red); XCTAssertTrue(g.blocks.isEmpty)
        g.paint(red, on: a, from: -1, to: 1); XCTAssertEqual(g.blocks[0].start, 0)
    }

    func testRulerSnapsToBeats() {
        var song = Song(title: "s", videoID: "abc_DEF-123")
        XCTAssertFalse(GridRuler(song).hasBeat); XCTAssertEqual(GridRuler(song).firstBar, 0)
        song.setTapped(bpm: 100, at: 10)
        let r = GridRuler(song)
        XCTAssertEqual(r.firstBar, -5)
        let s = r.snap(10.7, 11.3, cell: 1); XCTAssertEqual(s.from, 10.6, accuracy: 0.001); XCTAssertEqual(s.to, 11.8, accuracy: 0.001)
        let back = r.snap(11.3, 10.7, cell: 1); XCTAssertEqual(back.from, s.from); XCTAssertEqual(back.to, s.to)
        XCTAssertEqual(r.snap(0.1, 0.1, cell: 4).from, 0)
        song.setTapped(bpm: 200, at: 0); XCTAssertEqual(GridRuler(song).cells, [1, 2, 4], "no fast blinking")
        song.setTapped(bpm: 160, at: 0); XCTAssertEqual(GridRuler(song).cells, [0.25, 0.5, 1, 2, 4])
    }

    func testBlocksRunLights() {
        let k = Fixture(name: "k", profile: .miniKinta), l = Fixture(name: "l", profile: .ukingPar, address: 17)
        var d = desk(k, l)
        for look in BlockLook.starters {
            d.wear(look, on: k.id); d.wear(look, on: l.id); d.setTempo(bpm: 120, beats: 0)
            XCTAssertGreaterThan(d.render()[0]![0], 0); XCTAssertGreaterThan(d.render()[0]![16], 0); XCTAssertEqual(d.render()[0]![1], 0, "no strobe")
            d.setTempo(bpm: 120, beats: 0.5); XCTAssertGreaterThan(d.render()[0]![0], 0, "the Kinta can't fade, so it stays on")
        }
        d.wear(BlockLook.starters[5], on: l.id); d.setTempo(bpm: 120, beats: 0.5); XCTAssertLessThan(d.render()[0]![16], 40, "beat")
        d.wear(nil, on: k.id); d.wear(nil, on: l.id)
        XCTAssertEqual(d.render()[0]![0], 0); XCTAssertEqual(d.render()[0]![16], 0); XCTAssertTrue(d.effects.isEmpty)
    }

    func testEachPartHasItsOwnKintaColors() throws {
        var everUsed = Set<Int>()
        for _ in 0..<200 {
            let kinds = ["Intro", "Verse", "Chorus", "Bridge", "Outro"], styles = KintaColor.styles(for: kinds, using: &random)
            XCTAssertEqual(styles.map(\.colors.count), [2, 3, 7, 2, 2]); XCTAssertEqual(styles.map(\.speed), [.slow, .medium, .wild, .slow, .slow])
            XCTAssertEqual(Set(styles[2].colors), [13, 28, 43, 58, 73, 88, 118], "the chorus is a 7-color chase")
            XCTAssertEqual(Set(styles.map { $0.colors[0] }).count, 5, "each starts differently")
            for s in styles { XCTAssertEqual(Set(s.colors).count, s.colors.count); XCTAssertTrue(KintaColor.isValid(s.colors)); everUsed.formUnion(s.colors) }
        }
        XCTAssertEqual(everUsed.count, 14, "every color turns up"); XCTAssertEqual(KintaColor.styles(for: [], using: &random), [])
        func names(_ levels: [SongAnalysis.Level]) -> [String] {
            ShowMaker.partNames(SongAnalysis(parts: levels.enumerated().map { .init(start: Double($0.offset) * 30, level: $0.element) }, notes: [], end: 999))
        }
        XCTAssertEqual(names([.quiet, .steady, .big, .steady, .big, .quiet, .big, .quiet]), ["Intro", "Verse", "Chorus", "Verse", "Chorus", "Bridge", "Chorus", "Outro"])
        XCTAssertEqual(names([.steady]), ["Verse"]); XCTAssertEqual(names([]), [])

        let k = Fixture(name: "Kinta", profile: .miniKinta), l = Fixture(name: "l", profile: .ukingPar, address: 17)
        var show = Show(); show.fixtures = [k, l]
        let levels: [SongAnalysis.Level] = [.quiet, .steady, .big, .steady, .big, .quiet, .big, .quiet]
        let a = SongAnalysis(parts: levels.enumerated().map { .init(start: Double($0.offset) * 10, level: $0.element) }, notes: [.init(time: 1, pitch: 0)], end: 80)
        let made = ShowMaker.make(a, title: "Song", bpm: 120, show: show, idea: 0, random: &random)
        let part = Dictionary(grouping: made.sections, by: \.name).mapValues { Set($0.map(\.kintaColors)) }
        XCTAssertEqual(part.count, 6); XCTAssertTrue(part.values.allSatisfy { $0.count == 1 }, "a chorus always has the chorus colors")
        XCTAssertEqual(Set(part.values).count, 6); XCTAssertEqual(part["End"], [nil])
        XCTAssertEqual(made.sections.map(\.kintaSpeed), [.slow, .medium, .wild, .medium, .wild, .slow, .wild, .slow, nil])
        let other = ShowMaker.make(a, title: "Other", bpm: 120, show: show, idea: 0, random: &random)
        XCTAssertNotEqual(made.sections.map(\.kintaColors), other.sections.map(\.kintaColors), "songs differ")

        show.scenes = made.scenes
        var song = Song(title: "Song", videoID: "abc_DEF-123"); song.setTapped(bpm: 120, at: 0); song.replaceSections(made.sections); song.analysis = a
        var looks = show.looks
        song.grid = SongGrid.from(song, show: show, length: 85, looks: &looks)
        func colors(_ t: Double) -> [Int]? { looks.first { $0.id == song.grid!.looks(at: t)[k.id] }?.kintaColors }
        for s in made.sections where s.name != "End" {
            XCTAssertEqual(colors(s.start + 5), s.kintaColors)
            XCTAssertEqual(looks.first { $0.id == song.grid!.looks(at: s.start + 5)[k.id] }?.kintaSpeed, s.kintaSpeed)
        }
        // On the lights: a verse goes through its whole set and nothing else.
        var d = desk(k, l); let verse = looks.first { $0.id == song.grid!.looks(at: 15)[k.id] }!, set = verse.kintaColors!
        d.wear(verse, on: k.id); let par = Array(d.render()[0]![16..<23])
        var seen = [Int(d.render()[0]![0])]
        for i in 1..<set.count { d.show(note: Double(i % 2), colors: [k.id: set]); seen.append(Int(d.render()[0]![0])) }
        XCTAssertEqual(seen, set); d.nextColor(colors: [k.id: set]); XCTAssertEqual(Int(d.render()[0]![0]), set[0]); XCTAssertEqual(Array(d.render()[0]![16..<23]), par)
        d.show.scenes = made.scenes; d.play(made.sections[2]); for _ in 0..<30 { d.advance(by: 0.1) }; XCTAssertEqual(Int(d.render()[0]![0]), made.sections[2].kintaColors![0], "without the grid too")

        show.songs = [song]; show.looks = looks; XCTAssertEqual(try Show(backup: show.backupData()), show)
        show.looks[0].kintaColors = [255]; XCTAssertThrowsError(try Show(backup: show.backupData()), "only real colors")

        // Shows from earlier versions play as they always did.
        var plain = verse; plain.kintaColors = nil; plain.kintaSpeed = nil; (plain.red, plain.green, plain.blue) = (1, 0, 0); d.wear(plain, on: k.id); d.show(note: 0); XCTAssertEqual(d.render()[0]![0], 43); d.show(note: 1); XCTAssertEqual(d.render()[0]![0], 58)
    }

    func testSaysWhyTheLightsAreDark() {
        let l = Fixture(name: "l", profile: .ukingPar)
        var d = desk(l); d.set([l.id], "dimmer", to: 1)
        XCTAssertNil(d.darkReason); d.endDarkness(); XCTAssertEqual(d.render()[0]![0], 255)
        d.master = 0.5; XCTAssertNil(d.darkReason); d.endDarkness(); XCTAssertEqual(d.master, 0.5, "only when there's a warning")
        d.master = 0.05; XCTAssertEqual(d.darkReason, .masterLow)
        d.master = 0; XCTAssertEqual(d.darkReason, .masterDown); XCTAssertEqual(d.render()[0]![0], 0)
        d.blackout = true; XCTAssertEqual(d.darkReason, .blackout)
        d.endDarkness(); XCTAssertEqual(d.darkReason, .masterDown, "then the other reason"); d.endDarkness()
        XCTAssertNil(d.darkReason); XCTAssertEqual(d.render()[0]![0], 255)
    }

    func testALookCanHoldAnyKintaColor() {
        let k = Fixture(name: "Kinta", profile: .miniKinta), l = Fixture(name: "l", profile: .ukingPar, address: 17)
        var d = desk(k, l), look = BlockLook(name: "x", red: 0, green: 0, blue: 1)
        d.wear(look, on: k.id); XCTAssertEqual(d.render()[0]![0], 43, "the main color until he picks one")
        for color in KintaColor.all {
            look.tapKintaColor(color.id); XCTAssertEqual(look.kintaColors, [color.id], "one at a time")
            d.wear(look, on: k.id); d.wear(look, on: l.id)
            XCTAssertEqual(Int(d.render()[0]![0]), color.id); XCTAssertEqual(d.render()[0]![1], 0, "no strobe")
            XCTAssertEqual(Array(d.render()[0]![17..<20]), [0, 0, 255], "the pars keep the main color")
            XCTAssertEqual(look.rgb(on: k), color.rgb); XCTAssertEqual(look.rgb(on: l), [0, 0, 1]); XCTAssertEqual(look.rgb(on: nil), [0, 0, 1])
        }
        look.tapKintaColor(208); XCTAssertNil(look.kintaColors, "tapping again takes it away")
        look.followsTune = true; look.tapKintaColor(103); look.tapKintaColor(73); XCTAssertEqual(look.kintaColors, [103, 73])
        look.tapKintaColor(103); XCTAssertEqual(look.kintaColors, [73])
    }

    func testNotesTurnTheKinta() {
        let k = Fixture(name: "Kinta", profile: .miniKinta), l = Fixture(name: "l", profile: .ukingPar, address: 17)
        var d = desk(k, l)
        func place() -> Int { Int(d.render()[0]![2]) }
        let notes = BlockLook(name: "n", red: 1, green: 0, blue: 0, spin: BlockLook.turnsWithNotes)
        d.wear(notes, on: k.id); XCTAssertEqual(place(), 64, "starts in the middle")
        let par = Array(d.render()[0]![16..<23])
        for start in [true, false] {
            for _ in 0..<5 { let old = place(); d.turn(isHigh: start); XCTAssertTrue(start ? place() > old : place() < old, "a run of notes keeps going the same way") }
            for _ in 0..<40 { d.turn(isHigh: start); XCTAssertTrue((1...127).contains(place()), "never starts spinning") }
            let old = place(); d.turn(isHigh: !start); XCTAssertGreaterThan(abs(place() - old), 30, "then back the other way")
        }
        for i in 0..<20 { let old = place(); d.turn(isHigh: i % 2 == 0); if i > 9 { XCTAssertGreaterThan(abs(place() - old), 44, "wide swings when notes go back and forth") } }
        let here = place(); d.wear(notes, on: k.id); XCTAssertEqual(place(), here, "a new block doesn't jump")
        XCTAssertEqual(Array(d.render()[0]![16..<23]), par)
        d.turn(isHigh: true, on: []); XCTAssertEqual(place(), here)
        for (spin, value) in [("Stop", 0), ("Fast", 255)] {
            d.wear(BlockLook(name: "s", red: 1, green: 0, blue: 0, spin: spin), on: k.id); d.turn(isHigh: true); XCTAssertEqual(place(), value, "left alone")
        }
        let low = [0.1, 0.2, 0.1, 0.3, 0.1, 0.2, 0.3, 0.1], song = SongAnalysis(parts: [], notes: low.enumerated().map { .init(time: Double($0.offset), pitch: $0.element) }, end: 9)
        let high = song.notes.map { song.isHigh($0) }; XCTAssertTrue(high.contains(true) && high.contains(false), "a low verse still goes both ways"); XCTAssertTrue(high[3]); XCTAssertFalse(high[4])
    }

    func testPlaylistsAreSavedAndKeepTheirOrder() throws {
        var show = Show(); let songs = ["a", "b", "c"].map { Song(title: $0, videoID: "abc_DEF-123") }; show.songs = songs
        let old = try show.backupData(); var json = try JSONSerialization.jsonObject(with: old) as! [String: Any]; json["playlists"] = nil
        XCTAssertEqual(try Show(backup: JSONSerialization.data(withJSONObject: json)), show, "backups from before playlists still open")
        var list = Playlist(name: "New Year's Eve"); list.entries = [0, 1, 2, 0].map { .init(songID: songs[$0].id) }; show.playlists = [list]
        XCTAssertEqual(try Show(backup: show.backupData()), show); XCTAssertEqual(show.entries(of: list).map(\.song.title), ["a", "b", "c", "a"])
        _ = show.deleteSong(songs[1].id); XCTAssertEqual(show.entries(of: list).map(\.song.title), ["a", "c", "a"])
        let shown = show.entries(of: list).map(\.entry.id); show.playlists[0].reorder([shown[2], shown[0], shown[1]])
        XCTAssertEqual(show.entries(of: show.playlists[0]).map(\.entry.id), [shown[2], shown[0], shown[1]])
        show.bringBackSong(songs[1].id); XCTAssertEqual(show.entries(of: show.playlists[0]).map(\.song.title), ["a", "a", "c", "b"], "a song that comes back is on the list again")
    }

    func testPagesFollowTheSongAndWaitAfterTurningByHand() {
        for start in [0, -5] {
            var t = PageTurner(), shown = start
            func play(_ bar: Int, _ bars: Int = 4) { if let next = t.next(songBar: start + bar, shown: shown, bars: bars, from: start) { shown = next } }
            for bar in 0..<10 { play(bar); XCTAssertEqual(shown, start + bar / 4 * 4) }
            // He goes back two pages while the song is in bar 9.
            shown = start; t.turnedByHand(songBar: start + 9, bars: 4, from: start)
            for bar in 9..<12 { play(bar); XCTAssertEqual(shown, start, "stays where he went") }
            play(12); XCTAssertEqual(shown, start + 12, "then follows again"); play(16); XCTAssertEqual(shown, start + 16)
            // Zooming while he's away doesn't pull him back. Scrubbing does.
            shown = start; t.turnedByHand(songBar: start + 17, bars: 4, from: start); play(17, 2); play(17, 2); XCTAssertEqual(shown, start); play(18, 2); XCTAssertEqual(shown, start + 18)
            shown = start; t.turnedByHand(songBar: start + 18, bars: 4, from: start); play(30); XCTAssertEqual(shown, start + 28)
            // Turning Follow song on goes straight to the song.
            shown = start; t.turnedByHand(songBar: start + 30, bars: 4, from: start); t.start(); play(30); XCTAssertEqual(shown, start + 28)
        }
    }

    func testSongWaitsThroughAHiccup() {
        var clock = SongClock(), last = 0.0, late = 0.0
        clock.report(time: 0, isPlaying: true, at: 100)
        for i in 1...3600 {
            let real = Double(i) / 60, now = 100 + real
            if i % 600 == 0 { late += 0.5 }   // The player stumbles every ten seconds.
            if i % 6 == 0 { clock.report(time: real - late, isPlaying: true, at: now) }
            let here = clock.position(at: now)
            XCTAssertGreaterThanOrEqual(here, last, "at \(real)"); last = here
            if i % 600 > 60 { XCTAssertEqual(here, real - late, accuracy: 0.06, "caught up at \(real)") }
        }
        // Moving in the song, pausing and loops are still followed at once.
        clock.report(time: last - 0.5, isPlaying: false, at: 160.05); XCTAssertEqual(clock.position(at: 160.05), last - 0.5, accuracy: 0.001)
        clock.report(time: last - 0.6, isPlaying: true, at: 160.1); XCTAssertEqual(clock.position(at: 160.1), last - 0.6, accuracy: 0.001)
        clock.report(time: 10, isPlaying: true, at: 160.2); XCTAssertEqual(clock.position(at: 160.2), 10, accuracy: 0.001)
    }

    func testPageStaysThroughAHiccup() {
        var t = PageTurner()
        XCTAssertEqual(t.next(songBar: 4, soon: 4, shown: 0, bars: 4, from: 0), 4)
        XCTAssertNil(t.next(songBar: 3, soon: 4, shown: 4, bars: 4, from: 0), "fell back a little")
        XCTAssertNil(t.next(songBar: 4, soon: 4, shown: 4, bars: 4, from: 0))
        XCTAssertEqual(t.next(songBar: 3, soon: 3, shown: 4, bars: 4, from: 0), 0, "went back for real")
        XCTAssertEqual(t.next(songBar: 3, soon: nil, shown: 4, bars: 4, from: 0), 0, "moved while paused")
        XCTAssertNil(t.next(songBar: 3, soon: 4, shown: 0, bars: 4, from: 0), "doesn't turn early")
    }

    func testSmallClockFixesNeverGoBack() {
        for bpm in [96.0, 128, 160] {
            var clock = SongClock(), last = 0.0, turner = PageTurner(), shown = 0, back = 0, turned = 0
            clock.report(time: 0, isPlaying: true, at: 100)
            for i in 1...12000 {   // 200 s, looked at 60 times a second
                let real = Double(i) / 60, now = 100 + real
                // The player's reports come late, by a different amount each time.
                if i % 6 == 0 { clock.report(time: max(0, real - Double(i * 7 % 11) * 0.025), isPlaying: true, at: now) }
                let here = clock.position(at: now)
                XCTAssertGreaterThanOrEqual(here, last, "at \(real)")
                if i > 300 { XCTAssertEqual(here, real, accuracy: 0.2) }
                last = here
                let time = (here * 10).rounded(.down) / 10
                if let next = turner.next(songBar: Int(time * bpm / 240), shown: shown, bars: 4, from: 0) {
                    if next < shown { back += 1 } else { turned += 1 }
                    shown = next
                }
            }
            XCTAssertEqual(back, 0, "pages only turn forward"); XCTAssertGreaterThan(turned, 15)
            clock.report(time: 20, isPlaying: true, at: 301); XCTAssertEqual(clock.position(at: 301), 20, accuracy: 0.001, "a real jump back is followed")
        }
    }

    func testQuarterBeatsNeverFlashTooFast() {
        let lights = [UUID(), UUID(), UUID()], looks = [UUID(), UUID(), UUID()]
        /// Checks every light and the whole room, and gives how often the first light comes on.
        func check(_ g: SongGrid, _ what: String, to end: Double) -> Int {
            let safe = FlashGuard(g), dt = 0.002; var was: [UUID: UUID] = [:], cameOn: [UUID: Double] = [:], changed: [UUID: Double] = [:], room = -9.0, count = 0
            for i in 0..<Int(end / dt) {
                let t = Double(i) * dt, now = safe.looks(at: t)
                if was.isEmpty && !now.isEmpty { XCTAssertGreaterThan(t - room, 0.34, "room, \(what) at \(t)"); room = t }
                for l in lights where was[l] != now[l] && now[l] != nil {
                    if was[l] == nil { XCTAssertGreaterThan(t - cameOn[l, default: -9], 0.34, "light, \(what) at \(t)"); cameOn[l] = t; if l == lights[0] { count += 1 } }
                    else { XCTAssertGreaterThan(t - changed[l, default: -9], 0.16, "color, \(what) at \(t)") }
                    changed[l] = t
                }
                was = now
            }
            return count
        }
        for bpm in [70.0, 100, 120, 140, 166] {
            let q = 15 / bpm; var blink = SongGrid(), chase = SongGrid(), colors = SongGrid(), sides = SongGrid()
            for i in 0..<64 { let a = Double(i) * q, b = a + q
                if i % 2 == 0 { blink.paint(looks[0], on: lights[0], from: a, to: b); sides.paint(looks[0], on: lights[i / 2 % 2], from: a, to: b) }
                chase.paint(looks[0], on: lights[i % 3], from: a, to: b); colors.paint(looks[i % 3], on: lights[0], from: a, to: b) }
            XCTAssertGreaterThan(check(blink, "blink \(bpm)", to: 64 * q), 8, "it still blinks"); _ = check(chase, "chase \(bpm)", to: 64 * q)
            _ = check(sides, "sides \(bpm)", to: 64 * q); XCTAssertEqual(check(colors, "colors \(bpm)", to: 64 * q), 1, "never dark")
        }
        // A mess.
        for _ in 0..<30 { var g = SongGrid(); for _ in 0..<150 { let a = Double.random(in: 0..<15, using: &random); g.paint(looks.randomElement(using: &random)!, on: lights.randomElement(using: &random)!, from: a, to: a + Double.random(in: 0.09..<0.6, using: &random)) }
            _ = check(g, "random", to: 16) }
        // Everything that could be drawn before plays exactly the same.
        for bpm in [60.0, 97, 120, 166] { let h = 30 / bpm; var g = SongGrid()
            for l in lights { for i in 0..<120 where Bool.random(using: &random) { g.paint(looks.randomElement(using: &random)!, on: l, from: Double(i) * h, to: Double(i + 1) * h) } }
            let safe = FlashGuard(g); for i in 0..<480 { let t = (Double(i) + 0.5) * h / 4; XCTAssertEqual(safe.looks(at: t), g.looks(at: t), "\(bpm) at \(t)") } }
        // A single quarter, and a long block soon after a short one.
        var g = SongGrid(); g.paint(looks[0], on: lights[0], from: 1, to: 1.125); g.paint(looks[0], on: lights[0], from: 1.25, to: 3)
        let safe = FlashGuard(g); XCTAssertEqual([0.99, 1.01, 1.12, 1.13, 1.3, 1.4, 2.9, 3.1].map { safe.looks(at: $0)[lights[0]] != nil }, [false, true, true, false, false, true, true, false])
        // A light that its look keeps off isn't lit.
        XCTAssertTrue(FlashGuard(g) { _ in true }.looks(at: 2).isEmpty)
    }

    func testShownColorsAreTheRealOnes() {
        let k = Fixture(name: "Kinta", profile: .miniKinta), l = Fixture(name: "l", profile: .ukingPar, address: 17)
        func sent(_ look: BlockLook) -> Int { var d = desk(k, l); d.wear(look, on: k.id); return Int(d.render()[0]![0]) }
        func parts(_ id: Int) -> [[Double]] { KintaColor.all.first { $0.id == id }!.parts }
        // Any main color: what's drawn is what the Kinta is told to do.
        for r in [0, 0.35, 0.6, 1.0] { for g in [0, 0.35, 0.6, 1.0] { for b in [0, 0.35, 0.6, 1.0] {
            let look = BlockLook(name: "x", red: r, green: g, blue: b)
            XCTAssertEqual(look.colors(on: k, hasNotes: true), [parts(sent(look))]); XCTAssertEqual(look.colors(on: l, hasNotes: true), [[[r, g, b]]])
        } } }
        for color in KintaColor.all { var look = BlockLook(name: "x", red: 1, green: 0, blue: 0); look.kintaColors = [color.id]
            XCTAssertEqual(look.colors(on: k, hasNotes: true), [parts(sent(look))]) }
        var chase = BlockLook(name: "c", red: 1, green: 0, blue: 0, followsTune: true); chase.kintaColors = [43, 13, 73]
        XCTAssertEqual(chase.colors(on: k, hasNotes: true), [43, 13, 73].map(parts)); XCTAssertEqual(chase.colors(on: k, hasNotes: false), [parts(43)], "nothing to follow")
        var d = desk(k, l); d.wear(chase, on: k.id); var seen: [[[Double]]] = []
        for _ in 0..<3 { seen.append(parts(Int(d.render()[0]![0]))); d.nextColor(on: [k.id], colors: [k.id: [43, 13, 73]]) }
        XCTAssertEqual(seen, chase.colors(on: k, hasNotes: true), "the same order")
        XCTAssertEqual(chase.rgb(on: k), [0, 0, 1], "blocks have one plain color, the first"); XCTAssertEqual(chase.rgb(on: l), [1, 0, 0])
        XCTAssertEqual(BlockLook.starters.last!.rgb(on: l), [0, 1, 1], "a rainbow doesn't look like the red one")
        // Without colors of its own, it can show any of the usual ones, and no others.
        chase.kintaColors = nil; let usual = chase.colors(on: k, hasNotes: true); d.wear(chase, on: k.id); var used = Set<[[Double]]>()
        for i in 0..<200 { d.show(note: Double(i * 37 % 100) / 100, on: [k.id]); used.insert(parts(Int(d.render()[0]![0]))) }
        XCTAssertEqual(used, Set(usual))
        chase.offLights = [k.id]; XCTAssertEqual(chase.colors(on: k, hasNotes: true), []); XCTAssertEqual(chase.colors(on: l, hasNotes: true).count, 1)
        XCTAssertEqual(BlockLook.starters.last!.colors(on: l, hasNotes: true).count, 6, "a rainbow"); XCTAssertEqual(BlockLook.starters.last!.colors(on: k, hasNotes: true).count, 1, "the Kinta can't")
    }

    func testALookCanSayWhichLightsAreOn() throws {
        let lights = [UUID(), UUID(), UUID()], old = UUID()
        for combination in 0..<8 {
            var look = BlockLook(name: "x", red: 1, green: 0, blue: 0); look.offLights = lights.indices.filter { combination & (1 << $0) == 0 }.map { lights[$0] }
            for row in lights {
                var g = SongGrid(); for l in lights { g.paint(old, on: l, from: 0, to: 10) }
                g.draw(look, on: row, of: lights, from: 2, to: 4)
                let want = Dictionary(uniqueKeysWithValues: lights.indices.filter { combination & (1 << $0) != 0 }.map { (lights[$0], look.id) })
                XCTAssertEqual(g.looks(at: 3), want, "combination \(combination)")
                for t in [1.0, 5] { XCTAssertEqual(g.looks(at: t).count, 3) }
            }
        }
        let plain = BlockLook(name: "y", red: 1, green: 0, blue: 0); var g = SongGrid(); g.draw(plain, on: lights[1], of: lights, from: 0, to: 2)
        XCTAssertEqual(g.looks(at: 1), [lights[1]: plain.id], "other looks still go on one row")
        var show = Show(); show.looks = [plain]; XCTAssertFalse(String(decoding: try show.backupData(), as: UTF8.self).contains("offLights"))
        show.looks[0].offLights = [lights[0]]; XCTAssertEqual(try Show(backup: show.backupData()), show)
    }

    func testCopyAndPaste() {
        let a = UUID(), b = UUID(), c = UUID(), red = UUID(), blue = UUID()
        var g = SongGrid(); g.paint(red, on: a, from: 0, to: 6); g.paint(blue, on: a, from: 7, to: 8); g.paint(blue, on: b, from: 4, to: 5); g.paint(red, on: c, from: 0, to: 40)
        let clip = g.copy([a, b], from: 4, to: 8); XCTAssertEqual(clip.length, 4); XCTAssertEqual(clip.blocks.count, 3, "a long block is cut at the edge")
        g.paint(blue, on: b, from: 20, to: 30); let before = g
        g.paste(clip, at: 21, on: c)
        for t in [0.5, 1.5, 2.5, 3.5] { for id in [a, b] { XCTAssertEqual(g.looks(at: 21 + t)[id], before.looks(at: 4 + t)[id], "the same, with the same gaps") } }
        for t in [0.5, 4.5, 7.5, 20.5, 25.5, 29.5] { XCTAssertEqual(g.looks(at: t), before.looks(at: t), "nothing else changes") }
        XCTAssertEqual(g.looks(at: 22)[c], red, "several lights stay on their own tracks"); XCTAssertTrue(g.isValid)
        XCTAssertEqual(Set(g.blocks.map(\.id)).count, g.blocks.count)
        // One light's copy can go on another light, over itself too.
        let one = g.copy([a], from: 4, to: 8); g.paste(one, at: 10, on: b); XCTAssertEqual([11.0, 12.5, 13.5].map { g.looks(at: $0)[b] }, [red, nil, blue]); XCTAssertNil(g.looks(at: 11)[a])
        g.paste(one, at: 6, on: a); XCTAssertEqual([5.0, 7, 8.5, 9.5].map { g.looks(at: $0)[a] }, [red, red, nil, blue])
        // An empty copy clears a place.
        g.paste(g.copy([a], from: 60, to: 62), at: 0, on: a); XCTAssertNil(g.looks(at: 1)[a]); XCTAssertEqual(g.looks(at: 3)[a], red)
    }

    func testWildChorusChangesOnlyTheChorus() throws {
        let k = Fixture(name: "Kinta", profile: .miniKinta), l = Fixture(name: "l", profile: .ukingPar, address: 17)
        let old = [13, 103, 28, 148, 43]
        func section(_ name: String, _ start: Double, _ colors: [Int]?, _ speed: KintaSpeed?) -> SongSection {
            var s = SongSection(name: name, start: start); s.kintaColors = colors; s.kintaSpeed = speed; return s
        }
        var verse = BlockLook(name: "Verse Kinta", red: 0, green: 0, blue: 1, followsTune: true); verse.kintaColors = [43, 148, 193]; verse.kintaSpeed = .medium
        var chorus = BlockLook(name: "Chorus Kinta", red: 1, green: 0, blue: 0, spin: BlockLook.turnsWithNotes, followsTune: true); chorus.kintaColors = old; chorus.kintaSpeed = .fast
        let par = BlockLook(name: "Big", red: 1, green: 0, blue: 0)
        var song = Song(title: "26", videoID: "abc_DEF-123"); var g = SongGrid()
        for t in [0.0, 20] { g.paint(verse.id, on: k.id, from: t, to: t + 10); g.paint(chorus.id, on: k.id, from: t + 10, to: t + 20); g.paint(par.id, on: l.id, from: t, to: t + 20) }
        song.grid = g; song.replaceSections([section("Verse", 0, verse.kintaColors, .medium), section("Chorus", 10, old, .fast), section("Verse", 20, verse.kintaColors, .medium), section("Chorus", 30, old, .fast)])
        var looks = [verse, chorus, par]; let before = song
        XCTAssertTrue(song.canHaveWildChorus); song.makeChorusWild(looks: &looks, using: &random); XCTAssertFalse(song.canHaveWildChorus)
        XCTAssertEqual(Array(looks.prefix(3)), [verse, chorus, par], "looks other songs may use don't change"); XCTAssertEqual(looks.count, 4)
        XCTAssertEqual(looks[3].kintaSpeed, .wild); XCTAssertEqual(looks[3].kintaColors!.count, 7); XCTAssertEqual(looks[3].kintaColors![0], 13); XCTAssertEqual(looks[3].spin, chorus.spin)
        for t in [5.0, 25] { XCTAssertEqual(song.grid!.looks(at: t), before.grid!.looks(at: t)) }
        for t in [15.0, 35] { XCTAssertEqual(song.grid!.looks(at: t), [k.id: looks[3].id, l.id: par.id]) }
        XCTAssertEqual(song.sections.map(\.kintaSpeed), [.medium, .wild, .medium, .wild]); XCTAssertEqual(song.sections[0], before.sections[0])
        // Earlier and newer shows aren't offered it.
        for (colors, speed) in [(old, nil), (nil, nil), (KintaColor.chase(from: 13, using: &random), .wild)] as [([Int]?, KintaSpeed?)] {
            var s = before; s.replaceSections([section("Chorus", 0, colors, speed)]); XCTAssertFalse(s.canHaveWildChorus)
            let same = s, was = looks; s.makeChorusWild(looks: &looks, using: &random); XCTAssertEqual(s, same); XCTAssertEqual(looks, was)
        }
    }

    func testBlinksAreShortAndNeverQuick() {
        let k = Fixture(name: "Kinta", profile: .miniKinta), l = Fixture(name: "l", profile: .ukingPar, address: 17)
        var d = desk(k, l); d.wear(BlockLook(name: "n", red: 1, green: 0, blue: 0, spin: BlockLook.turnsWithNotes), on: k.id); d.wear(BlockLook(name: "p", red: 1, green: 0, blue: 0), on: l.id)
        let par = Array(d.render()[0]![16..<23]), place = d.render()[0]![2]
        d.blink(on: [k.id]); XCTAssertEqual(d.render()[0]![0], 0); XCTAssertEqual(d.render()[0]![1], 0, "the light's own strobe stays off")
        XCTAssertEqual(d.render()[0]![2], place, "it keeps its place"); XCTAssertEqual(Array(d.render()[0]![16..<23]), par, "the pars don't blink")
        for _ in 0..<8 { d.advance(by: 0.025) }; XCTAssertEqual(d.render()[0]![0], 13, "back by itself")
        for _ in 0..<20 { d.advance(by: 0.025) }
        // Even when asked all the time.
        var starts: [Double] = [], was = false
        for i in 0..<400 { d.blink(on: [k.id]); let dark = d.render()[0]![0] == 0; if dark && !was { starts.append(Double(i) * 0.025) }; was = dark; d.advance(by: 0.025) }
        XCTAssertGreaterThan(starts.count, 20); XCTAssertGreaterThan(zip(starts, starts.dropFirst()).map { $1 - $0 }.min()!, 0.34, "under three a second")
        XCTAssertEqual([0.0, 1.9, 2.1, 7.9, 8.1, -1].map(KintaSpeed.isBurst), [true, true, false, false, true, false])
    }

    func testKintaSpeedsMoveDifferently() {
        let k = Fixture(name: "Kinta", profile: .miniKinta)
        func run(_ speed: KintaSpeed?) -> (turn: Int, glide: Int) {
            var d = desk(k); d.wear(BlockLook(name: "n", red: 1, green: 0, blue: 0, spin: BlockLook.turnsWithNotes), on: k.id)
            let speeds = speed.map { [k.id: $0] } ?? [:], a = Int(d.render()[0]![2])
            d.turn(isHigh: false, speeds: speeds); let b = Int(d.render()[0]![2]); d.wear(BlockLook(name: "n", red: 1, green: 0, blue: 0, spin: "Stop"), on: k.id)
            d.wear(BlockLook(name: "n", red: 1, green: 0, blue: 0, spin: BlockLook.turnsWithNotes), on: k.id)
            for _ in 0..<40 { d.glide(speeds: speeds); d.advance(by: 0.025) }
            return (a - b, Int(d.render()[0]![2]) - a)
        }
        let slow = run(.slow), medium = run(.medium), fast = run(.fast), wild = run(.wild), usual = run(nil)
        XCTAssertGreaterThan(medium.turn, slow.turn + 8); XCTAssertGreaterThan(fast.turn, medium.turn + 8)
        XCTAssertGreaterThan(medium.glide, slow.glide + 8); XCTAssertGreaterThan(fast.glide, medium.glide + 20)
        XCTAssertGreaterThan(wild.turn, fast.turn + 4)
        for speed in KintaSpeed.allCases { XCTAssertGreaterThanOrEqual(speed.longest, ShowMaker.shortestChange, "never flashes quickly") }
        XCTAssertEqual(usual.turn, 35, accuracy: 1); XCTAssertEqual(usual.glide, 31, accuracy: 2)
    }

    func testShowsMadeEarlierKeepTheirLooks() throws {
        let k = Fixture(name: "Kinta", profile: .miniKinta)
        var show = Show(); show.fixtures = [k]
        var look = BlockLook(name: "Verse Kinta", red: 1, green: 0, blue: 0, spin: BlockLook.turnsWithNotes, followsTune: true); look.kintaColors = [13, 208, 88]
        var section = SongSection(name: "Verse", start: 0); section.kintaColors = [13, 208, 88]
        var song = Song(title: "a", videoID: "abc_DEF-123"); song.replaceSections([section]); song.grid = SongGrid(); song.grid?.paint(look.id, on: k.id, from: 0, to: 9)
        show.looks = [look]; show.songs = [song]; show.scenes = [LightScene(name: "mine", fadeSeconds: 1, look: [:])]
        let data = try show.backupData()
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("kintaSpeed"), "the same file an earlier version saved")
        let opened = try Show(backup: data); XCTAssertEqual(opened, show); XCTAssertNil(opened.looks[0].kintaSpeed); XCTAssertNil(opened.songs[0].sections[0].kintaSpeed)
    }

    func testKintaKeepsMovingBetweenNotes() {
        let k = Fixture(name: "Kinta", profile: .miniKinta)
        var d = desk(k)
        func place() -> Int { Int(d.render()[0]![2]) }
        func run(_ seconds: Double, glide: Bool = true) -> [Int] {
            (0..<Int(seconds * 40)).map { i in if glide && i % 3 == 0 { d.glide() }; d.advance(by: 0.025); return place() }
        }
        let notes = BlockLook(name: "n", red: 1, green: 0, blue: 0, spin: BlockLook.turnsWithNotes)
        d.wear(notes, on: k.id); _ = run(0.1)
        d.turn(isHigh: false); let low = place(); let after = run(0.5); XCTAssertLessThan(after.last!, low, "carries on the way the note sent it")
        let long = run(20); XCTAssertTrue(long.allSatisfy { (1...127).contains($0) }, "never starts spinning")
        XCTAssertLessThan(long.min()!, 4); XCTAssertGreaterThan(long.max()!, 124)
        XCTAssertLessThan(zip(long, long.dropFirst()).map { abs($1 - $0) }.max()!, 3, "smooth")
        for i in 0..<(long.count - 12) { XCTAssertGreaterThan(Set(long[i..<(i + 12)]).count, 1, "never still") }
        d.wear(notes, on: k.id); XCTAssertLessThan(abs(place() - long.last!), 2)
        _ = run(0.5, glide: false); let rest = place(); _ = run(2, glide: false); XCTAssertEqual(place(), rest, "stops when the song does")
        for (spin, value) in [("Stop", 0), ("Fast", 255)] {
            d.wear(BlockLook(name: "s", red: 1, green: 0, blue: 0, spin: spin), on: k.id); XCTAssertEqual(Set(run(1)), [value], "left alone")
        }
        d.wear(notes, on: k.id)
        var seen: [UInt8] = []; for _ in 0..<7 { d.nextColor(); seen.append(d.render()[0]![0]) }; XCTAssertEqual(Set(seen).count, 7, "goes through every color")
        d.wear(nil, on: k.id); let dark = d.render()[0]!; d.nextColor(); _ = run(1); XCTAssertEqual(d.render()[0]!, dark, "a dark Kinta stays dark and still")
    }

    func testPartsBecomeBlocks() throws {
        let k = Fixture(name: "Kinta", profile: .miniKinta)
        let l = Fixture(name: "l", profile: .ukingPar, address: 17), r = Fixture(name: "r", profile: .ukingPar, address: 33)
        var show = Show(); show.fixtures = [k, l, r]
        let a = SongAnalysis(parts: [.init(start: 0, level: .quiet), .init(start: 10, level: .big), .init(start: 20, level: .steady), .init(start: 30, level: .big)],
                             notes: [.init(time: 1, pitch: 0)], end: 40)
        let made = ShowMaker.make(a, title: "Song", bpm: 120, show: show, idea: 0, random: &random)
        show.scenes = made.scenes
        var song = Song(title: "Song", videoID: "abc_DEF-123"); song.setTapped(bpm: 120, at: 0); song.replaceSections(made.sections)
        var looks = show.looks
        let g = SongGrid.from(song, show: show, length: 45, looks: &looks)
        XCTAssertEqual(g.looks(at: 5).count, 3)
        for t in stride(from: 10.25, to: 20, by: 0.5) {
            let on = g.looks(at: t); XCTAssertNotNil(on[k.id]); XCTAssertNotEqual(on[l.id] == nil, on[r.id] == nil, "pars take turns")
        }
        XCTAssertNotEqual(g.looks(at: 10.25)[l.id] == nil, g.looks(at: 10.75)[l.id] == nil)
        XCTAssertEqual(looks.first { $0.id == g.looks(at: 35)[l.id] }?.motion, .rainbow)
        XCTAssertEqual(looks.first { $0.id == g.looks(at: 5)[k.id] }?.followsTune, true)
        XCTAssertEqual(looks.first { $0.id == g.looks(at: 5)[k.id] }?.spin, BlockLook.turnsWithNotes)
        XCTAssertTrue(g.looks(at: 41).isEmpty, "dark at the end")
        let count = looks.count; _ = SongGrid.from(song, show: show, length: 45, looks: &looks); XCTAssertEqual(looks.count, count, "looks are reused")
        song.grid = g; show.songs = [song]; show.looks = looks
        XCTAssertEqual(try Show(backup: show.backupData()), show)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: show.backupData()) as? [String: Any]); old["looks"] = nil
        XCTAssertEqual(try Show(backup: JSONSerialization.data(withJSONObject: old)).looks, BlockLook.starters)
    }

    // MARK: Listening

    /// Kick on each beat, snare on 2 and 4, and a hat in between.
    private func drums(bpm: Double, seconds: Double, rate: Double = 16000) -> [Float] {
        var out = [Float](repeating: 0, count: Int(seconds * rate)), seed: UInt32 = 1
        let period = 60 / bpm
        for i in out.indices {
            seed = seed &* 1664525 &+ 1013904223
            let noise = Double(seed) / Double(UInt32.max) * 2 - 1
            let t = Double(i) / rate, beat = Int(t / period), since = t - Double(beat) * period
            var x = sin(2 * Double.pi * 60 * since) * exp(-since * 25) + noise * 0.02
            if beat % 2 == 1 { x += noise * exp(-since * 30) * 0.6 }
            if since > period / 2 { x += noise * exp(-(since - period / 2) * 80) * 0.2 }
            out[i] = Float(x * 0.1)
        }
        return out
    }

    private func listen(_ sound: [Float], preferring bpm: Double? = nil) -> (beats: [BeatFollower.Beat], follower: BeatFollower) {
        var detector = BeatDetector(sampleRate: 16000), follower = BeatFollower(), beats: [BeatFollower.Beat] = []
        detector.preferredBPM = bpm
        for start in stride(from: 0, to: sound.count, by: 1600) {
            let end = min(start + 1600, sound.count)
            if let e = detector.process(Array(sound[start..<end])), let b = follower.update(e, at: Double(end) / 16000) { beats.append(b) }
        }
        return (beats, follower)
    }

    func testHearsSpeedAndBeat() throws {
        for bpm in [84.0, 120, 143] {
            let beat = try XCTUnwrap(listen(drums(bpm: bpm, seconds: 9)).beats.last)
            XCTAssertEqual(beat.bpm, bpm, accuracy: 1)
            let steps = beat.time * bpm / 60
            XCTAssertEqual((steps - steps.rounded()) * 60 / bpm, 0, accuracy: 0.03, "beat time at \(bpm)")
        }
    }

    func testPreferenceChoosesHalfOrDoubleSpeed() throws {
        let sound = drums(bpm: 80, seconds: 9)
        XCTAssertEqual(try XCTUnwrap(listen(sound, preferring: 80).beats.last).bpm, 80, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(listen(sound, preferring: 160).beats.last).bpm, 160, accuracy: 2)
    }

    func testIgnoresSilenceAndNoiseAndKeepsTempoAfterMusicStops() {
        XCTAssertTrue(listen([Float](repeating: 0, count: 16000 * 8)).beats.isEmpty)
        var seed: UInt32 = 7
        let noise = (0..<16000 * 12).map { _ -> Float in seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / 1e9 }
        XCTAssertTrue(listen(noise).beats.isEmpty)
        let (_, follower) = listen(drums(bpm: 120, seconds: 8) + noise + noise)
        XCTAssertFalse(follower.isFollowing)
        XCTAssertEqual(follower.beat?.bpm ?? 0, 120, accuracy: 3)
    }

    func testFollowMovesToNearestBeatOnly() {
        var d = desk()
        d.advance(by: 1.55)   // 3.1 beats at 120 BPM
        d.follow(bpm: 120, secondsSinceBeat: 0)
        XCTAssertEqual(d.beats, 3, accuracy: 0.001)
        d.follow(bpm: 120, secondsSinceBeat: 0.45)   // 0.9 beats after one, so 0.1 before the next
        XCTAssertEqual(d.beats, 2.9, accuracy: 0.001)
        d.follow(bpm: 120.1, secondsSinceBeat: 0); XCTAssertEqual(d.show.bpm, 120)
        d.follow(bpm: 126.04, secondsSinceBeat: 0); XCTAssertEqual(d.show.bpm, 126)
        d.follow(bpm: .nan, secondsSinceBeat: 0); XCTAssertEqual(d.show.bpm, 126)
    }

    // MARK: Mini Kinta

    func testKintaColorsMastersAndBlackout() {
        let f = Fixture(name: "k", profile: .miniKinta, address: 15)
        var d = desk(f)
        func out() -> [UInt8] { Array(d.render()[0]![14..<18]) }
        XCTAssertEqual(out(), [0, 0, 0, 0], "dark until turned up")
        d.set([f.id], "dimmer", to: 0.4)
        XCTAssertEqual(out(), [58, 0, 0, 0])
        d.setColor([f.id], r: 1, g: 0, b: 0); XCTAssertEqual(out()[0], 13)
        d.setColor([f.id], r: 0, g: 1, b: 1); XCTAssertEqual(out()[0], 118)
        d.setColor([f.id], r: 1, g: 0.8, b: 0); XCTAssertEqual(out()[0], 73)
        d.set([f.id], "other:Auto show", to: 60.0 / 255); XCTAssertEqual(out()[3], 60)
        d.master = 0.5; XCTAssertEqual(out()[0], 73, "a master must not change the color")
        d.blackout = true; XCTAssertEqual(out(), [0, 0, 0, 0])
        d.setOverride(universe: 0, channel: 15, value: 13); XCTAssertEqual(out()[0], 0)
        d.blackout = false; XCTAssertEqual(out()[0], 13)
    }

    func testKintaColorJumpsInsteadOfFading() {
        let f = Fixture(name: "k", profile: .miniKinta)
        var d = desk(f)
        d.set([f.id], "dimmer", to: 1); d.setColor([f.id], r: 1, g: 0, b: 0)
        let key = f.profile.channels[0].key
        d.recall(LightScene(name: "s", fadeSeconds: 4, look: [f.id: ["dimmer": 1, key: 58.0 / 255]]))
        d.advance(by: 0.1)
        XCTAssertEqual(d.render()[0]?[0], 58)
    }

    func testUkingUsesSevenChannels() {
        let f = Fixture(name: "u", profile: .ukingPar, address: 8)
        var d = desk(f)
        d.set([f.id], "dimmer", to: 1); d.setColor([f.id], r: 1, g: 0, b: 0)
        XCTAssertEqual(Array(d.render()[0]![7..<14]), [255, 255, 0, 0, 0, 0, 0])
    }

    func testShowsSavedByTheFirstVersionStillOpen() throws {
        let old = #"{"attribute":"red","name":"Red","isFine":false,"defaultValue":1}"#
        XCTAssertNil(try JSONDecoder().decode(ProfileChannel.self, from: Data(old.utf8)).options)
    }

    // MARK: Effects

    func testChaseLightsOneAtATime() {
        let fixtures = (0..<4).map { Fixture(name: "\($0)", profile: dimmer, address: $0 + 1) }
        var show = Show(); show.fixtures = fixtures; show.bpm = 60
        var d = ControlState(show: show)
        d.set(fixtures.map(\.id), "dimmer", to: 1)
        d.apply(Effect(kind: .chase, fixtureIDs: fixtures.map(\.id), cyclesPerBeat: 1))
        for i in 0..<4 {
            let out = Array(d.render()[0]!.prefix(4))
            XCTAssertEqual(out.enumerated().map { $0.element == 255 ? $0.offset : -1 }.filter { $0 >= 0 }, [i])
            d.advance(by: 0.25)
        }
    }

    func testRainbowAndCircleStayInRange() {
        let f = Fixture(name: "h", profile: head)
        var d = desk(f)
        d.set([f.id], "dimmer", to: 1); d.set([f.id], "pan", to: 0.95)
        d.apply(Effect(kind: .rainbow, fixtureIDs: [f.id])); d.apply(Effect(kind: .circle, fixtureIDs: [f.id]))
        for _ in 0..<200 {
            d.advance(by: 0.033)
            XCTAssertTrue(d.resolved(f).values.allSatisfy { (0...1).contains($0) })
        }
    }

    func testColorRoundTrip() {
        for h in stride(from: 0.0, to: 1.0, by: 0.05) {
            let c = ColorMath.rgb(hue: h, saturation: 0.7)
            let back = ColorMath.hueSaturation(r: c.r, g: c.g, b: c.b)
            XCTAssertEqual(back.hue, h, accuracy: 1e-9)
            XCTAssertEqual(back.saturation, 0.7, accuracy: 1e-9)
        }
        XCTAssertTrue(ColorMath.rgb(hue: 0, saturation: 1) == (1, 0, 0))
    }

    // MARK: Patch

    func testPatchHelpers() {
        var show = Show()
        show.fixtures = [Fixture(name: "a", profile: rgbw, address: 1), Fixture(name: "b", profile: rgbw, address: 9)]
        XCTAssertEqual(show.nextFreeAddress(universe: 0, count: 4), 5)
        XCTAssertEqual(show.nextFreeAddress(universe: 0, count: 5), 13)
        XCTAssertEqual(show.nextFreeAddress(universe: 1, count: 5), 1)
        XCTAssertNil(show.nextFreeAddress(universe: 0, count: 501))
        XCTAssertEqual(show.conflicts(for: Fixture(name: "c", profile: rgbw, address: 4)).map(\.name), ["a"])
        let run = Show.run(of: rgbw, count: 3, name: "Par", universe: 0, address: 505)
        XCTAssertEqual(run.map { [$0.universe, $0.address] }, [[0, 505], [0, 509], [1, 1]])
    }

    func testShowSurvivesSaving() throws {
        let f = Fixture(name: "a", profile: head)
        var d = desk(f)
        d.set([f.id], "dimmer", to: 0.3)
        d.show.scenes = [d.capture(name: "s", fadeSeconds: 1, fixtureIDs: [f.id])]
        d.show.outputs = [OutputTarget(name: "n", host: "10.0.0.2")]
        XCTAssertEqual(try JSONDecoder().decode(Show.self, from: JSONEncoder().encode(d.show)), d.show)
    }

    // MARK: Real sockets

    func testEngineOverTheNetwork() throws {
        let node = try UDPSocket(localPort: 26454)
        let f = Fixture(name: "a", profile: dimmer, universe: 3, address: 5)
        var show = Show(); show.fixtures = [f]; show.outputs = [OutputTarget(name: "n", host: "127.0.0.1")]
        let engine = DeskEngine(state: ControlState(show: show), localPort: 26455, remotePort: 26454)
        engine.start()
        defer { engine.stop() }
        engine.edit { $0.set([f.id], "dimmer", to: 1) }
        func latest(after seconds: Double) -> [[UInt8]] {
            Thread.sleep(forTimeInterval: seconds)
            var all: [[UInt8]] = []
            while let p = node.receive() { all.append(p.bytes) }
            return all
        }
        let first = latest(after: 0.4)
        XCTAssertEqual(first.last?[14], 3)
        XCTAssertEqual(first.last?[18 + 4], 255)
        let idle = latest(after: 2)
        XCTAssertTrue((70...84).contains(idle.count), "a still picture is sent all the time, got \(idle.count)")
        XCTAssertTrue(idle.allSatisfy { $0[18 + 4] == 255 })
        let numbers = idle.map { Int($0[12]) }
        XCTAssertTrue(zip(numbers, numbers.dropFirst()).allSatisfy { $1 == $0 % 255 + 1 }, "in order, none skipped")
        engine.edit { $0.removeFixtures([f.id]) }
        let gone = latest(after: 0.4)
        XCTAssertEqual(gone.last?[18 + 4], 0, "removed fixture goes dark")
        XCTAssertEqual(latest(after: 1).count, 0)
    }

    func testDiscoveryStillWorksAfterRestart() throws {
        let node = try UDPSocket(localPort: 26464)
        let engine = DeskEngine(state: ControlState(), localPort: 26465, remotePort: 26464)
        engine.start()
        Thread.sleep(forTimeInterval: 0.1)
        engine.start()
        Thread.sleep(forTimeInterval: 0.1)
        defer { engine.stop() }
        engine.scan(extraHosts: ["127.0.0.1"])
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(node.receive()?.bytes, ArtNet.poll())
        var reply = [UInt8](repeating: 0, count: 239)
        reply.replaceSubrange(0..<10, with: Array("Art-Net".utf8) + [0, 0, 0x21])
        // Like many real nodes, answer to the fixed port and not to the sender's port.
        try node.send(reply, host: "127.0.0.1", port: 26465)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(engine.snapshot().nodes.map(\.host), ["127.0.0.1"])
    }
}
