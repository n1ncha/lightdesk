import Foundation

/// Makes a light show for the song that's open.
///
/// A music file is read directly. For a video or an Apple Music song, the microphone listens while it plays once.
extension AppModel {
    enum ShowStep: Equatable {
        case idle
        /// Waiting for the microphone, then for the song to start.
        case starting, waiting
        case listening
        case thinking
    }

    var canMakeShow: Bool {
        guard showStep == .idle, syncStep == .idle, let song, !isFileMissing else { return false }
        return song.audioFile != nil || songProblem == nil
    }

    /// `fresh` hears the song again. Otherwise a song that was heard before just gets different ideas.
    func makeShow(fresh: Bool = false) {
        guard canMakeShow, let song else { return }
        stopPerforming()
        showMessage = nil
        if song.analysis != nil && !fresh {
            useShow(for: song.id, idea: (song.idea ?? -1) + 1)
        } else if let file = song.audioFile {
            showStep = .thinking
            let id = song.id
            Task {
                let heard = await Task.detached(priority: .userInitiated) { MusicFiles.record(file) }.value
                await think(heard, startsAt: 0, id: id)
            }
        } else {
            // Heard through a late speaker, everything would land in the wrong place.
            guard !offerSync() else { return }
            wasListening = hearing != .off
            if !wasListening { toggleListening() }
            songPlayer.pause()
            showStep = .starting
        }
    }

    func stopMakingShow() {
        guard showStep != .idle, showStep != .thinking else { return }
        endListening("Stopped. Nothing was changed.")
    }

    /// Runs with every screen refresh.
    func followShowMaking() {
        let now = ProcessInfo.processInfo.systemUptime
        switch showStep {
        case .idle, .thinking:
            break
        case .starting:
            // The microphone's own message says what went wrong.
            if hearing == .off { showStep = .idle; return }
            guard hearing != .starting else { return }
            songPlayer.seek(to: 0)
            songPlayer.play()
            showStep = .waiting
            showStarted = now
        case .waiting:
            if isSongPlaying && songTime > 0.2 && songTime < 20 && now - showStarted > 0.5 {
                microphone.startRecording()
                showOffset = nil
                pausedAt = nil
                showStep = .listening
            } else if now - showStarted > 40 {
                endListening("The song didn't start, so there was nothing to hear. Press play to check it, then try again.")
            }
        case .listening:
            if hearing == .off { endListening("Listen was turned off, so the show wasn't made."); return }
            guard isSongPlaying else {
                let paused = pausedAt ?? now
                pausedAt = paused
                if songDuration - songTime < 3 || songTime < 1 || now - paused > 5 { finishListening() }
                return
            }
            pausedAt = nil
            // While the song plays without a break, this never changes.
            let offset = heardSongTime() - now
            if let first = showOffset, abs(offset - first) > 0.5 {
                endListening("The song skipped or stopped for a moment, perhaps for an ad. Try again, and let it play to the end.")
            } else {
                showOffset = showOffset.map { $0 * 0.98 + offset * 0.02 } ?? offset
            }
        }
    }

    private func endListening(_ message: String?) {
        _ = microphone.finishRecording()
        songPlayer.pause()
        if !wasListening && hearing != .off { toggleListening() }
        showStep = .idle
        showMessage = message
    }

    private func finishListening() {
        guard let id = songID, let offset = showOffset, let heard = microphone.finishRecording() else {
            endListening("The microphone stopped partway, so the show wasn't made. Try again.")
            return
        }
        endListening(nil)
        showStep = .thinking
        Task { await think(heard.recorder, startsAt: heard.start + offset, id: id) }
    }

    /// `startsAt` is the place in the song where the recording begins.
    private func think(_ recorder: SongRecorder?, startsAt: Double, id: UUID) async {
        let result = await Task.detached(priority: .userInitiated) { () -> (SongAnalysis?, (bpm: Double, firstBeat: Double)?) in
            guard let recorder else { return (nil, nil) }
            var meter = BeatMeter(sampleRate: recorder.rate)
            meter.process(recorder.samples)
            let beat = meter.result()
            return (SongAnalysis(recorder, beat: beat)?.moved(by: startsAt), beat)
        }.value
        showStep = .idle
        guard let i = show.songs.firstIndex(where: { $0.id == id }) else { return }
        guard let analysis = result.0 else {
            showMessage = "Not enough music was heard to make a show. Turn it up, or move the iPad closer to the speaker."
            return
        }
        let delay = speakerDelay
        edit { state in
            state.show.songs[i].analysis = analysis
            state.show.songs[i].heardDelay = state.show.songs[i].audioFile == nil ? delay : nil
            if let beat = result.1 { state.show.songs[i].takeBeat(bpm: beat.bpm, firstBeat: beat.firstBeat + startsAt) }
        }
        useShow(for: id, idea: show.songs[i].idea ?? 0)
    }

    private func useShow(for id: UUID, idea: Int) {
        guard let i = show.songs.firstIndex(where: { $0.id == id }), let analysis = show.songs[i].analysis else { return }
        let song = show.songs[i]
        var random = SystemRandomNumberGenerator()
        let made = ShowMaker.make(analysis, title: song.title, bpm: song.bpm ?? bpm, show: show, idea: idea, random: &random)
        let old = Set(song.madeSceneIDs ?? [])
        edit { state in
            state.show.scenes.removeAll { old.contains($0.id) }
            state.show.scenes += made.scenes
            state.show.songs[i].replaceSections(made.sections)
            state.show.songs[i].madeSceneIDs = made.scenes.map(\.id)
            state.show.songs[i].idea = idea % ShowMaker.ideaCount
        }
        // The show opens on the grid as blocks, ready to change.
        if songID == id {
            changeSong { song in
                if song.grid == nil { song.grid = SongGrid() }
                song.grid?.isOn = true
            }
            fillGridFromParts()
        }
        let beat = song.bpm == nil ? " No steady beat was found, so use Tap BPM to match the speed." : ""
        showMessage = "Your show is on the grid. Go to the start of the song and press play, then draw over anything you want to change." + beat
    }

    /// Only for the open song, and only if version 26 made its show.
    func makeChorusWild() {
        guard showStep == .idle, var new = song, new.canHaveWildChorus else { return }
        Self.autoBackups.add(state.show)
        var looks = show.looks, random = SystemRandomNumberGenerator()
        let before = Set(looks.map(\.id))
        new.makeChorusWild(looks: &looks, using: &random)
        // The looks this replaces go, unless he changed them or they're still in use.
        let used = Set((show.songs.filter { $0.id != new.id } + [new]).flatMap { $0.grid?.blocks ?? [] }.map(\.lookID))
        let stale = (new.madeLooks ?? []).filter { !used.contains($0.id) }
        new.madeLooks = (new.madeLooks ?? []).filter { used.contains($0.id) } + looks.filter { !before.contains($0.id) }
        rememberGrid()
        edit { $0.show.looks = looks.filter { !stale.contains($0) } }
        changeSong { $0 = new }
        playedSection = nil
        showLightsNow()
        showMessage = "The chorus of this song is wild now. Nothing else changed. To go back, tap Undo on the Grid page."
    }

    /// Whether the open song has notes for the Kinta to follow.
    var canFollowTune: Bool {
        song?.analysis?.notes.isEmpty == false
            && show.fixtures.contains { !$0.profile.hasColor && $0.profile.colorChoices != nil }
    }
}
