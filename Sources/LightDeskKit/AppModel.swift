import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    /// One for the whole app, however often the system makes the scene again.
    static let shared = AppModel()

    /// Everything about the desk. While lights are moving this changes many times a second, so views
    /// with menus must not read it: redrawing a view makes its open menu miss taps. They use the
    /// next four instead, which only change when they are really different.
    private(set) var state: ControlState
    /// `bpm` keeps the current speed, because that also moves while the app listens.
    private(set) var show: Show
    private(set) var bpm: Double
    private(set) var effects: [Effect] = []
    private(set) var activeSceneID: UUID?
    /// The part of the song that's playing.
    private(set) var currentSectionID: UUID?
    private(set) var frames: [Int: [UInt8]] = [:]
    private(set) var status = DeskEngine.Status()
    private(set) var nodes: [ArtNetNode] = []
    private(set) var isScanning = false
    var saveError: String?
    /// Selected fixtures in the order they were tapped; effects run in this order.
    var selection: [UUID] = []

    enum Hearing { case off, starting, noSound, searching, following }
    private(set) var hearing = Hearing.off
    /// True for the first part of each beat while following the music.
    private(set) var isOnBeat = false
    var microphoneProblem: String?

    /// The song that's open, and where its video is.
    private(set) var songID: UUID?
    private(set) var songTime = 0.0
    private(set) var songDuration = 0.0
    private(set) var isSongPlaying = false
    var songProblem: String?
    var addSongProblem: String?
    /// How late the speakers play, in seconds. Wireless ones can be quite far behind the video.
    /// It's remembered for each speaker. `SpeakerSync.swift` takes care of these.
    var speakerDelay: Double {
        get { currentDelay }
        set {
            currentDelay = min(3, max(0, newValue))
            saveDelay()
        }
    }
    var currentDelay = 0.0
    var speaker = Speaker.unknown
    var syncStep = SyncStep.idle
    var syncMessage: String?
    var isSyncShown = false
    /// True for a moment at each test click.
    var isSyncFlash = false
    var isTestingSync = false
    @ObservationIgnored let syncPlayer = SyncPlayer()
    @ObservationIgnored var syncStarted = 0.0
    @ObservationIgnored var syncStarts: [Double] = []
    @ObservationIgnored var syncTimer: Timer?
    @ObservationIgnored var lightsBeforeSync: LightScene?
    @ObservationIgnored var wasSyncOffered: Set<String> = []

    @ObservationIgnored private(set) lazy var player: VideoPlayer = {
        let player = VideoPlayer()
        player.onReport = { [weak self] in self?.videoMoved($0) }
        player.onProblem = { [weak self] in self?.songProblem = $0 }
        return player
    }()
    @ObservationIgnored private let music = MusicPlayer()
    @ObservationIgnored private lazy var library: LibraryPlayer = {
        let library = LibraryPlayer()
        library.onProblem = { [weak self] in self?.songProblem = $0 }
        return library
    }()
    /// The song whose speed is being measured.
    private(set) var measuringID: UUID?
    private(set) var isAddingFile = false
    @ObservationIgnored private var songClock = SongClock()
    /// Reports from before a jump finishes would show the old place, so they wait.
    @ObservationIgnored private var jumpTarget: (time: Double, deadline: Double)?
    @ObservationIgnored var playedSection: SongSection?
    @ObservationIgnored private let engine: DeskEngine
    @ObservationIgnored let microphone = Microphone()
    /// Making a light show, which `ShowBuilder.swift` takes care of.
    var showStep = ShowStep.idle
    var showMessage: String?
    @ObservationIgnored var wasListening = false
    @ObservationIgnored var showStarted = 0.0
    @ObservationIgnored var showOffset: Double?
    @ObservationIgnored var pausedAt: Double?
    @ObservationIgnored private var lastNoteCheck = 0.0
    /// Earlier versions of the open song's grid, for undo. `GridControl.swift` takes care of these.
    var gridHistory: [GridStep] = []
    /// Playing the lights live, which `PerformControl.swift` takes care of.
    var isPerforming = false
    var isRecording = false
    /// The loop's place, in bars. No length means no loop.
    var loopFirstBar = 0
    var loopBars: Int? = 4
    var padSnap: Double? = 0.5
    var isLatching = false
    /// Whether each time around starts clean, instead of adding to the last.
    var isFreshTakes = false
    var takes: [Take] = []
    var heldPads: [HeldPad] = []
    @ObservationIgnored var loopRecorder: LoopRecorder?
    @ObservationIgnored var recordingBase: SongGrid?
    @ObservationIgnored var recordingTakes = 0
    @ObservationIgnored var didDraw = false
    @ObservationIgnored var performTimer: Timer?
    @ObservationIgnored var lastPlace = 0.0
    /// The last time the loop went back: when, and from which place.
    @ObservationIgnored var loopJump: (host: Double, from: Double)?
    @ObservationIgnored var isWrapDue = false
    /// The playlist that's playing.
    var run: PlaylistRun?
    @ObservationIgnored var runNotes = PlaylistNotes()
    var playlistMessage: String?
    @ObservationIgnored var isSongsPageShown = false
    /// What the grid last put on each light, or nil if something else may have changed them.
    /// Copied blocks, until another song is opened.
    var gridClip: GridClip?
    @ObservationIgnored var wornLooks: [UUID: BlockLook]?
    @ObservationIgnored var safe: (grid: SongGrid, looks: [BlockLook], guarded: FlashGuard)?
    @ObservationIgnored private var gridTimer: Timer?
    /// For each light, the song time of the last color change made for the tune, and the colors it goes through.
    @ObservationIgnored private var lastColorTimes: [UUID: Double] = [:]
    @ObservationIgnored private var tuneColors: [UUID: [Int]] = [:]
    /// When each light began the part it's in.
    @ObservationIgnored private var tuneStarts: [UUID: Double] = [:]
    @ObservationIgnored private var microphoneStarted = 0.0
    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var savedShow: Show
    @ObservationIgnored private var lastAutoBackup = Date()
    @ObservationIgnored private var taps: [Date] = []

    init() {
        let (show, problem) = Self.load()
        let initial = ControlState(show: show)
        state = initial
        self.show = show
        bpm = show.bpm
        savedShow = show
        saveError = problem
        engine = DeskEngine(state: initial)
        watchSpeaker()
        // A copy of what was there when the app opened, before anything changes.
        if problem == nil { Self.autoBackups.add(show) }
    }

    var selectedFixtures: [Fixture] { selection.compactMap { id in show.fixtures.first { $0.id == id } } }

    /// The only way the desk is changed, so the engine, screen and saved file stay in step.
    func edit(_ body: (inout ControlState) -> Void) {
        publish(engine.edit(body))
        if state.show != savedShow { scheduleSave() }
    }

    private func publish(_ new: ControlState) {
        state = new
        if bpm != new.show.bpm { bpm = new.show.bpm }
        if effects != new.effects { effects = new.effects }
        if activeSceneID != new.activeSceneID { activeSceneID = new.activeSceneID }
        var calm = new.show
        calm.bpm = show.bpm
        if calm != show { show = new.show }
    }

    func startIfNeeded() {
        if refreshTimer == nil { resume() }
    }

    func resume() {
        engine.start()
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        gridTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 40, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followGrid() }
        }
    }

    private func refresh() {
        let latest = engine.snapshot()
        // Only publish what moved, so a still desk doesn't redraw the screen.
        if latest.frames != frames { frames = latest.frames; publish(latest.state) }
        if latest.status != status { status = latest.status }
        if latest.nodes != nodes { nodes = latest.nodes }
        if state.isFading != latest.state.isFading { publish(latest.state) }
        followMusic(beats: latest.state.beats)
        followSong()
        followPlaylist()
        followShowMaking()
        followSync()
    }

    // MARK: Selection

    func toggle(_ id: UUID) {
        if let i = selection.firstIndex(of: id) { selection.remove(at: i) } else { selection.append(id) }
    }

    func removeFixtures(_ ids: Set<UUID>) {
        selection.removeAll { ids.contains($0) }
        edit { $0.removeFixtures(ids) }
    }

    /// Swaps the patch for our real lights. Outputs and custom fixture types are kept.
    func loadMyLights() {
        let mine = Setup.makeShow()
        selection = []
        edit { state in
            state.removeFixtures(Set(state.show.fixtures.map(\.id)))
            state.clearOverrides()
            state.show.fixtures = mine.fixtures
            state.show.scenes = mine.scenes
        }
    }

    func restore(_ show: Show) {
        selection = []
        openSong(nil)
        Self.autoBackups.add(state.show)
        edit { $0.replaceShow(show) }
    }

    func loadPracticeLights() {
        let practice = Setup.makePracticeShow()
        edit {
            $0.show.fixtures = practice.fixtures
            $0.show.scenes += practice.scenes
        }
    }

    // MARK: Network

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        engine.scan(extraHosts: show.outputs.map(\.host))
        Task {
            try? await Task.sleep(for: .seconds(5))
            isScanning = false
        }
    }

    // MARK: Tempo

    func tapTempo() {
        let now = Date()
        if let last = taps.last, now.timeIntervalSince(last) > 2 { taps = [] }
        taps = Array((taps + [now]).suffix(5))
        guard taps.count >= 2, let first = taps.first else { return }
        let beat = now.timeIntervalSince(first) / Double(taps.count - 1)
        guard beat > 0 else { return }
        edit { $0.show.bpm = min(240, max(20, (60 / beat).rounded())) }
        if hearing != .off { microphone.prefer(bpm) }
        if isSongPlaying { changeSong { $0.setTapped(bpm: bpm, at: heardSongTime()) } }
    }

    func startOnBeat() {
        edit { $0.startOnBeat() }
        if isSongPlaying { changeSong { $0.setOne(at: heardSongTime(), bpm: bpm) } }
    }

    // MARK: Songs

    var song: Song? { show.songs.first { $0.id == songID } }

    /// The place in the song that's coming out of the speakers now.
    func heardSongTime(at host: Double = ProcessInfo.processInfo.systemUptime) -> Double {
        // Just after a loop goes back, a late speaker is still playing the end of it.
        if let jump = loopJump, host - jump.host < speakerDelay { return jump.from - speakerDelay + (host - jump.host) }
        return songClock.position(at: host) - speakerDelay
    }

    func addSong(videoID: String) {
        let song = Song(title: "New song", videoID: videoID, sections: [SongSection(name: "Start", start: 0)])
        edit { $0.show.songs.append(song) }
        openSong(song.id)
    }

    /// Set for songs that aren't videos.
    private var polledPlayer: (any PolledPlayer)? {
        if song?.audioFile != nil { return music }
        return song?.libraryItem != nil ? library : nil
    }

    var songPlayer: any SongPlayer { polledPlayer ?? player }

    func playOrPause() {
        if !isSongPlaying { goToLoop() }
        runNotes.pausedAt = isSongPlaying ? ProcessInfo.processInfo.systemUptime : nil
        isSongPlaying ? songPlayer.pause() : songPlayer.play()
    }

    /// A video has to stay on screen to play. Other songs don't.
    func leaveSongs() {
        isSongsPageShown = false
        guard song?.videoID != nil else { return }
        if isSongPlaying { runNotes.pausedAt = ProcessInfo.processInfo.systemUptime }
        player.pause()
    }

    func pauseSong() {
        if isSongPlaying { runNotes.pausedAt = ProcessInfo.processInfo.systemUptime }
        songPlayer.pause()
    }

    /// Opens a song at its start, even if it's open already.
    func reopenSong(_ id: UUID) {
        let isSameVideo = songID == id && song?.videoID != nil
        if songID == id { songID = nil }
        openSong(id)
        if isSameVideo { player.seek(to: 0) }
    }

    var isFileMissing: Bool { song?.audioFile.map { !MusicFiles.exists($0) } ?? false }

    /// Adds a music file as a new song, or gives an existing song its file back.
    func addFile(_ url: URL, to existing: UUID? = nil) {
        isAddingFile = true
        Task {
            do {
                let name = try await Task.detached { try MusicFiles.bringIn(url) }.value
                var id = existing
                if let existing, let i = show.songs.firstIndex(where: { $0.id == existing }) {
                    edit { $0.show.songs[i].audioFile = name }
                } else {
                    let song = Song(title: url.deletingPathExtension().lastPathComponent, audioFile: name,
                                    sections: [SongSection(name: "Start", start: 0)])
                    edit { $0.show.songs.append(song) }
                    id = song.id
                }
                isAddingFile = false
                songID = nil
                openSong(id)
                if song?.bpm == nil, let id { await measure(name, for: id) }
            } catch {
                isAddingFile = false
                addSongProblem = "That file couldn't be added. Songs downloaded with an Apple Music or Spotify subscription are copy-protected. For Apple Music, use Add song > Apple Music instead."
            }
        }
    }

    func addLibrarySong(title: String, item: LibraryItem, bpm: Double?) {
        // Most songs have no speed filled in, which reads as 0.
        let known = bpm.flatMap { (40...240).contains($0) ? $0 : nil }
        let song = Song(title: title, libraryItem: item, bpm: known, sections: [SongSection(name: "Start", start: 0)])
        edit { $0.show.songs.append(song) }
        openSong(song.id)
    }

    /// Asks once. Returns false, and says why, if songs can't be picked.
    func canUseLibrary() async -> Bool {
        do {
            try await LibraryPlayer.askPermission()
            return true
        } catch {
            addSongProblem = error.localizedDescription
            return false
        }
    }

    private func loadLibrarySong(_ item: LibraryItem, for id: UUID) {
        Task {
            do {
                try await LibraryPlayer.askPermission()
                guard songID == id else { return }
                try library.load(item)
            } catch {
                if songID == id { songProblem = error.localizedDescription }
            }
        }
    }

    private func measure(_ name: String, for id: UUID) async {
        measuringID = id
        let result = await Task.detached(priority: .userInitiated) { MusicFiles.measure(name) }.value
        if measuringID == id { measuringID = nil }
        // Leave it alone if the speed was tapped in the meantime.
        guard let result, let i = show.songs.firstIndex(where: { $0.id == id }), show.songs[i].bpm == nil else { return }
        edit { $0.show.songs[i].setMeasured(bpm: result.bpm, firstBeat: result.firstBeat) }
    }

    func scaleSong(_ factor: Double) {
        changeSong { $0.scale(factor) }
        if hearing != .off, let bpm = song?.bpm { microphone.prefer(bpm) }
    }

    func openSong(_ id: UUID?) {
        guard id != songID || id == nil else { return }
        // Choosing another song ends a playlist.
        if let run, run.songID != id { self.run = nil }
        stopPerforming()
        takes = []
        stopMakingShow()
        songID = id
        songClock = SongClock()
        jumpTarget = nil
        songProblem = nil
        showMessage = nil
        playedSection = nil
        gridHistory = []
        gridClip = nil
        wornLooks = nil
        songTime = 0
        songDuration = 0
        isSongPlaying = false
        music.unload()
        library.unload()
        guard let song else { player.unload(); return }
        UserDefaults.standard.set(song.id.uuidString, forKey: Self.lastSongKey)
        if let bpm = song.bpm, song.beatOne == nil { edit { $0.show.bpm = bpm } }
        if let id = song.videoID {
            player.load(id)
        } else if let name = song.audioFile {
            player.unload()
            guard MusicFiles.exists(name) else { return }
            do { try music.load(MusicFiles.url(name)); songDuration = music.duration }
            catch { songProblem = "This file couldn't be played." }
        } else if let item = song.libraryItem {
            player.unload()
            loadLibrarySong(item, for: song.id)
        }
    }

    /// Moves a song to Recently deleted, or the open one if none is named.
    func deleteSong(_ id: UUID? = nil) {
        guard let id = id ?? songID else { return }
        if id == songID { openSong(nil) }
        var unused: [String] = []
        edit { unused = $0.show.deleteSong(id) }
        unused.forEach(MusicFiles.delete)
    }

    func bringBackSong(_ id: UUID) { edit { $0.show.bringBackSong(id) } }

    // MARK: Last song

    private static let lastSongKey = "lastSong"

    /// Opens the song he was working on last, or the newest one.
    func openLastSong() {
        guard songID == nil else { return }
        let last = UserDefaults.standard.string(forKey: Self.lastSongKey).flatMap { UUID(uuidString: $0) }
        let song = show.songs.first { $0.id == last } ?? show.songs.last
        if let song { openSong(song.id) }
    }

    func changeSong(_ body: (inout Song) -> Void) {
        guard let i = show.songs.firstIndex(where: { $0.id == songID }) else { return }
        var song = show.songs[i]
        body(&song)
        if song != show.songs[i] { edit { $0.show.songs[i] = song } }
    }

    /// Adds a section at the moment that's playing.
    func addSection() {
        let now = max(0, heardSongTime())
        changeSong { $0.add(SongSection(name: "Part \($0.sections.count + 1)", start: now)) }
    }

    /// Changes a section. The lights show it straight away if the song is there.
    func changeSection(_ id: UUID, _ body: (inout SongSection) -> Void) {
        changeSong { $0.change(id, body) }
        if let now = song?.section(at: heardSongTime()), now.id == id { play(now) }
    }

    func saveSceneForSection(_ section: SongSection) {
        let scene = state.capture(name: "\(song?.title.prefix(16) ?? "Song") - \(section.name)", fadeSeconds: 0.5,
                                  fixtureIDs: show.fixtures.map(\.id))
        edit { $0.show.scenes.append(scene) }
        // The new scene already holds any trick that was running.
        changeSection(section.id) { $0.sceneID = scene.id; $0.trick = nil }
    }

    /// Goes to a section and shows its lights, even if the video is paused.
    func jump(to section: SongSection) {
        move(to: section.start)
        playedSection = nil
        play(section)
    }

    /// Goes to any place in the song.
    func seek(to time: Double) {
        let time = songDuration > 0 ? min(time, songDuration - 0.2) : time
        move(to: max(0, time))
        showLightsNow()
        if !isGridOn, let section = song?.section(at: max(0, time) + 0.03) { play(section) }
    }

    /// The player's own place, which is ahead of what's heard.
    var playerPlace: Double { songClock.position(at: ProcessInfo.processInfo.systemUptime) }

    /// Goes back to a loop's start without losing the beat.
    func loopBack(to place: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let isKeptGoing = songClock.isPlaying && polledPlayer != nil
        loopJump = (now, songClock.position(at: now))
        isWrapDue = true
        songPlayer.seek(to: place)
        songClock.report(time: place, isPlaying: false, at: now)
        // A video has to load first, so it's believed only once it says that it's playing.
        if isKeptGoing { songClock.report(time: place, isPlaying: true, at: now) }
        jumpTarget = (place, now + 2)
    }

    private func move(to place: Double) {
        loopJump = nil
        isWrapDue = false
        // Aim at when it's heard, not when the video shows it.
        let time = place + speakerDelay + 0.01
        runNotes.place = time
        songPlayer.seek(to: time)
        let now = ProcessInfo.processInfo.systemUptime
        songClock.report(time: time, isPlaying: false, at: now)
        jumpTarget = (time, now + 2)
    }

    private func play(_ section: SongSection) {
        guard !isGridOn else { return }
        // Renaming a section shouldn't restart its lights.
        if let last = playedSection, last.id == section.id, last.sceneID == section.sceneID, last.trick == section.trick { return }
        playedSection = section
        edit { $0.play(section) }
    }

    /// Tries a video again, or a file that wouldn't open.
    func retrySong() {
        songProblem = nil
        if song?.videoID != nil { player.reload() } else { let id = songID; songID = nil; openSong(id) }
    }

    private func videoMoved(_ report: VideoPlayer.Report) {
        let now = ProcessInfo.processInfo.systemUptime
        if let jump = jumpTarget {
            if abs(report.time - jump.time) > 1 && now < jump.deadline { return }
            jumpTarget = nil
        }
        // A new report proves that an earlier problem is over.
        if report.isPlaying && songProblem != nil { songProblem = nil }
        songClock.report(time: report.time, isPlaying: report.isPlaying, rate: report.rate, at: now)
        if songDuration != report.duration { songDuration = report.duration }
        if song?.title == "New song", !report.title.isEmpty { changeSong { $0.title = report.title } }
    }

    private func followSong() {
        guard let song else { return }
        if let polled = polledPlayer {
            polled.poll()
            videoMoved(VideoPlayer.Report(time: polled.time, isPlaying: polled.isPlaying, duration: polled.duration))
        }
        if isSongPlaying != songClock.isPlaying {
            isSongPlaying = songClock.isPlaying
            // The lights may have been changed by hand while it was paused.
            if isSongPlaying { wornLooks = nil }
        }
        let time = heardSongTime()
        let shown = (max(0, time) * 10).rounded(.down) / 10
        if songTime != shown { songTime = shown }
        let current = song.section(at: songTime + 0.05)?.id
        if currentSectionID != current { currentSectionID = current }
        guard isSongPlaying else { return }
        // Half a screen refresh early on average is closer than always being late.
        let section = song.section(at: time + 0.03)
        if isGridOn { playGrid(at: gridTime) } else if let section { play(section) }
        // The lights that follow the tune, or nil for all of them.
        let singers = isGridOn ? Set((wornLooks ?? [:]).filter(\.value.followsTune).keys) : nil
        let turners = isGridOn ? Set((wornLooks ?? [:]).filter(\.value.turnsWithNotes).keys) : nil
        let hasSingers = isGridOn ? singers?.isEmpty == false || turners?.isEmpty == false : section?.followsTune == true
        var colors: [UUID: [Int]] = [:], speeds: [UUID: KintaSpeed] = [:]
        if isGridOn {
            for (light, look) in wornLooks ?? [:] { colors[light] = look.kintaColors; speeds[light] = look.kintaSpeed }
        } else if let section {
            for light in show.fixtures where light.profile.id == FixtureProfile.miniKinta.id {
                colors[light.id] = section.kintaColors
                speeds[light.id] = section.kintaSpeed
            }
        }
        // A jump back starts over, but a tiny step back mustn't repeat a note.
        let noteStart = lastNoteCheck > time + 0.5 ? time - 0.1 : max(lastNoteCheck, time - 0.2)
        if hasSingers, let analysis = song.analysis {
            let note = analysis.note(after: noteStart, upTo: time + 0.03)
            let isNoteNear = analysis.note(after: time, upTo: time + ShowMaker.shortestChange) != nil
            let usualWait = min(2.5, max(1.2, 240 / (song.bpm ?? 120)))
            // Slower lights sit some notes out. No light is ever still: they glide between notes, and change
            // color by themselves if the next note is a while away.
            var changing = Set<UUID>(), stepping = Set<UUID>(), blinking = Set<UUID>(), turning = Set<UUID>()
            for light in show.fixtures.map(\.id) {
                let speed = speeds[light]
                // A new part's first color gets its time too. After a jump in the song, start over.
                let since = time - lastColorTimes[light, default: -99]
                if tuneColors[light] != colors[light] || since < -0.5 || since > 10 {
                    tuneColors[light] = colors[light]
                    tuneStarts[light] = time
                    lastColorTimes[light] = time
                    if speed != nil { continue }
                }
                let held = time - lastColorTimes[light, default: time]
                if speed == .wild {
                    // A steady chase, whatever the notes do. They still swing it around.
                    if held >= KintaSpeed.wild.longest {
                        stepping.insert(light)
                        lastColorTimes[light] = time
                        // Each blink goes with a new color, so it never flashes more often than the chase.
                        if KintaSpeed.isBurst(time - tuneStarts[light, default: time]), singers?.contains(light) != false,
                           colors[light] != nil { blinking.insert(light) }
                    }
                    if note != nil { turning.insert(light) }
                    continue
                }
                if note != nil {
                    if held >= speed?.hold ?? 0 { changing.insert(light); lastColorTimes[light] = time }
                    if speed != .slow || changing.contains(light) { turning.insert(light) }
                } else if held >= speed?.longest ?? usualWait, !isNoteNear {
                    stepping.insert(light)
                    lastColorTimes[light] = time
                }
            }
            let isHigh = note.map { analysis.isHigh($0) } ?? false
            edit { state in
                if let note {
                    state.show(note: note.pitch, on: singers.map(changing.intersection) ?? changing, colors: colors)
                    state.turn(isHigh: isHigh, on: turners.map(turning.intersection) ?? turning, speeds: speeds)
                }
                state.glide(on: turners, speeds: speeds)
                state.blink(on: blinking)
                if !stepping.isEmpty { state.nextColor(on: singers.map(stepping.intersection) ?? stepping, colors: colors) }
            }
        }
        lastNoteCheck = lastNoteCheck > time + 0.5 ? time + 0.03 : max(lastNoteCheck, time + 0.03)
        if hearing != .following, let bpm = song.bpm {
            edit { state in
                if let beats = song.beats(at: self.heardSongTime()) { state.setTempo(bpm: bpm, beats: beats) }
            }
        }
    }

    // MARK: Listening

    func toggleListening() {
        guard hearing == .off else {
            hearing = .off
            isOnBeat = false
            microphone.stop(keepSound: music.isPlaying)
            music.isMicrophoneOn = false
            microphone.prefer(nil)
            return
        }
        hearing = .starting
        Task {
            do {
                try await Microphone.askPermission()
                guard hearing == .starting else { return }
                microphoneStarted = ProcessInfo.processInfo.systemUptime
                try microphone.start()
                music.isMicrophoneOn = true
                hearing = .searching
            } catch {
                hearing = .off
                microphoneProblem = error.localizedDescription
            }
        }
    }

    /// The app can't listen in the background. `followMusic` starts it again afterwards.
    func pauseListening() {
        if hearing != .off && hearing != .starting { microphone.stop(keepSound: false) }
    }

    func canScaleTempo(_ factor: Double) -> Bool {
        (BeatDetector.slowest...BeatDetector.fastest).contains(bpm * factor)
    }

    /// For when the right beat is found at half or double speed.
    func scaleTempo(_ factor: Double) {
        guard canScaleTempo(factor) else { return }
        edit { $0.show.bpm *= factor }
        microphone.prefer(bpm)
        changeSong { if let old = $0.bpm, abs(old * factor / bpm - 1) < 0.02 { $0.bpm = bpm } }
    }

    private func followMusic(beats: Double) {
        guard hearing != .off, hearing != .starting else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let report = microphone.takeReport()
        // The sync clicks aren't music.
        if let beat = report.beat, syncStep == .idle {
            edit { $0.follow(bpm: beat.bpm, secondsSinceBeat: now - beat.time) }
            if isSongPlaying {
                // Remember a beat that counts as "1" on the desk, so the song keeps it.
                let one = now - state.beats.truncatingRemainder(dividingBy: 16) * 60 / beat.bpm
                changeSong { song in
                    song.learn(bpm: beat.bpm, beatAt: heardSongTime(at: song.beatOne == nil ? one : beat.time))
                }
            }
        }
        // A phone call, headphones or another app can stop the sound. Keep trying to get it back.
        if now - max(report.lastSound, microphoneStarted) > 2 {
            microphoneStarted = now
            try? microphone.start()
        }
        let heard: Hearing = report.isFollowing ? .following : report.level < 0.0003 ? .noSound : .searching
        if hearing != heard { hearing = heard }
        let onBeat = report.isFollowing && beats - beats.rounded(.down) < 0.3
        if isOnBeat != onBeat { isOnBeat = onBeat }
    }

    // MARK: Files

    static var autoBackups: AutoBackups { AutoBackups(folder: URL.documentsDirectory.appending(path: "Backups")) }
    private static var fileURL: URL { URL.documentsDirectory.appending(path: "show.json") }

    private static func load() -> (Show, String?) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return (Setup.makeShow(), nil) }
        do {
            return (try JSONDecoder().decode(Show.self, from: Data(contentsOf: fileURL)), nil)
        } catch {
            // Keep the unreadable file instead of saving an empty show over it.
            let backup = URL.documentsDirectory.appending(path: "show-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            return (Show(), "Your saved show couldn't be read. It was kept as \(backup.lastPathComponent) in the app's documents. To go back to an earlier copy, open Scenes > Automatic backups.")
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled { saveNow() }
        }
    }

    func saveNow() {
        let show = state.show
        guard show != savedShow else { return }
        do {
            try JSONEncoder().encode(show).write(to: Self.fileURL, options: .atomic)
            savedShow = show
            let now = Date()
            if now.timeIntervalSince(lastAutoBackup) > 600 {
                lastAutoBackup = now
                Self.autoBackups.add(show)
            }
        } catch {
            saveError = "Your show couldn't be saved: \(error.localizedDescription)"
        }
    }
}
