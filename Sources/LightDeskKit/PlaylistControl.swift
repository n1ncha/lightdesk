import Foundation

/// A playlist that's playing.
struct PlaylistRun: Equatable {
    enum Step { case starting, waiting, playing, ended }
    var listID: UUID
    var entryID: UUID
    var songID: UUID
    /// Its place on the list, from 0.
    var index: Int
    var step: Step
}

/// What only matters behind the scenes of a playlist that's playing.
struct PlaylistNotes {
    var since = 0.0
    var lastAsk = -Double.infinity
    /// How far the song got, in seconds.
    var place = 0.0
    var pausedAt: Double?
    /// Songs in a row that wouldn't play.
    var failures = 0
}

extension AppModel {
    // MARK: Lists

    func playlist(_ id: UUID?) -> Playlist? { show.playlists.first { $0.id == id } }

    func addPlaylist() -> UUID {
        let new = Playlist(name: "Playlist \(show.playlists.count + 1)")
        edit { $0.show.playlists.append(new) }
        return new.id
    }

    func changePlaylist(_ id: UUID, _ body: (inout Playlist) -> Void) {
        guard let i = show.playlists.firstIndex(where: { $0.id == id }) else { return }
        edit { body(&$0.show.playlists[i]) }
    }

    func deletePlaylist(_ id: UUID) {
        if run?.listID == id { stopPlaylist() }
        edit { $0.show.playlists.removeAll { $0.id == id } }
    }

    // MARK: Playing

    /// Plays a list from the start, or from one of its places.
    func startPlaylist(_ id: UUID, at entryID: UUID? = nil) {
        guard let list = playlist(id) else { return }
        let entries = show.entries(of: list)
        guard let index = entryID.map({ e in entries.firstIndex { $0.entry.id == e } }) ?? (entries.isEmpty ? nil : 0) else { return }
        runNotes.failures = 0
        playlistMessage = nil
        open(index, of: list, isPlaying: true)
    }

    /// The song that's playing goes on, but nothing follows it.
    func stopPlaylist() { run = nil }

    func nextInPlaylist() { moveInPlaylist(by: 1, byHand: true) }
    func previousInPlaylist() { moveInPlaylist(by: -1, byHand: true) }

    /// What a step from here leads to.
    func entryInPlaylist(by step: Int) -> (index: Int, song: Song)? {
        guard let run, let list = playlist(run.listID) else { return nil }
        let entries = show.entries(of: list)
        var index = run.index + step
        if let now = entries.firstIndex(where: { $0.entry.id == run.entryID }) {
            index = now + step
        } else if step > 0 {
            // The place it's in was taken off the list, so what came after has moved up.
            index = run.index + step - 1
        }
        return entries.indices.contains(index) ? (index, entries[index].song) : nil
    }

    private func moveInPlaylist(by step: Int, byHand: Bool) {
        guard let run, let list = playlist(run.listID) else { self.run = nil; return }
        guard let next = entryInPlaylist(by: step) else {
            if step > 0 { self.run = nil; playlistMessage = "\(list.name) is finished." }
            return
        }
        open(next.index, of: list, isPlaying: byHand || list.waits != true)
    }

    private func open(_ index: Int, of list: Playlist, isPlaying: Bool) {
        let place = show.entries(of: list)[index]
        // This is set first, because opening any other song ends the list.
        run = PlaylistRun(listID: list.id, entryID: place.entry.id, songID: place.song.id, index: index, step: isPlaying ? .starting : .waiting)
        let failures = runNotes.failures
        runNotes = PlaylistNotes(since: ProcessInfo.processInfo.systemUptime, failures: failures)
        reopenSong(place.song.id)
    }

    /// Goes on to the next song when one ends. Runs with every screen refresh.
    func followPlaylist() {
        guard var run else { return }
        guard let list = playlist(run.listID) else { self.run = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        func go(_ step: PlaylistRun.Step) {
            run.step = step
            runNotes.since = now
            self.run = run
        }
        switch run.step {
        case .starting:
            let waited = now - runNotes.since
            if runNotes.pausedAt != nil { go(.playing); return }
            // Late news about the last video could look like this one playing.
            if isSongPlaying {
                if waited > 1 { runNotes.failures = 0; runNotes.place = playerPlace; go(.playing) }
            } else if ((songProblem != nil || isFileMissing) && waited > 3) || waited > 45 {
                let title = song?.title ?? "A song"
                runNotes.failures += 1
                if runNotes.failures >= show.entries(of: list).count {
                    self.run = nil
                    playlistMessage = "None of the songs in \(list.name) would play."
                } else {
                    moveInPlaylist(by: 1, byHand: true)
                    playlistMessage = "\(title) wouldn't play, so it was skipped."
                }
            } else if songProblem == nil, song?.videoID != nil, !isSongsPageShown {
                // A video only plays while it's on the screen.
                runNotes.since = now
            } else if now - runNotes.lastAsk > 1 {
                runNotes.lastAsk = now
                songPlayer.play()
            }
        case .waiting:
            if isSongPlaying { go(.playing) }
        case .playing:
            if isSongPlaying {
                runNotes.place = playerPlace
                if let paused = runNotes.pausedAt, now - paused > 1 { runNotes.pausedAt = nil }
            } else if runNotes.pausedAt == nil, songDuration > 0, runNotes.place >= songDuration - 1.5 {
                go(.ended)
            }
        case .ended:
            // A Bluetooth speaker still has the end of the song to play.
            if isSongPlaying { go(.playing) } else if now - runNotes.since > max(0.5, speakerDelay + 0.2) { moveInPlaylist(by: 1, byHand: false) }
        }
    }
}
