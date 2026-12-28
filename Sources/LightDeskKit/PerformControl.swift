import Foundation
import LightDeskCore

/// Playing the lights by hand while the song plays, and recording that onto the grid in layers or takes.
extension AppModel {
    enum SongPage: Hashable { case parts, grid, perform }

    struct HeldPad: Equatable {
        /// Which pad on the screen.
        var pad: String
        var action: PadAction
        var lights: [UUID]
    }

    /// The loop as it was after one time around.
    struct Take: Identifiable {
        let id = UUID()
        var number: Int
        var firstBar: Int
        var bars: Int
        var from: Double
        var to: Double
        var grid: SongGrid
    }

    var songPage: SongPage { !isGridOn ? .parts : isPerforming ? .perform : .grid }

    func openSongPage(_ page: SongPage) {
        guard page != songPage else { return }
        stopPerforming()
        setGrid(on: page != .parts)
        guard page == .perform, let song else { return }
        isPerforming = true
        let ruler = GridRuler(song)
        loopFirstBar = max(ruler.firstBar, Int((ruler.beat(at: max(0, songTime)) / 4 + 1e-6).rounded(.down)))
        lastPlace = playerPlace
        performTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followLoop() }
        }
    }

    func stopPerforming() {
        guard isPerforming else { return }
        stopRecording()
        releasePads()
        performTimer?.invalidate()
        performTimer = nil
        isPerforming = false
    }

    // MARK: Loop

    /// The loop in seconds, or nil without one.
    var loop: (from: Double, to: Double)? {
        guard let song, let bars = loopBars else { return nil }
        let ruler = GridRuler(song)
        let from = max(0, ruler.time(ofBeat: Double(loopFirstBar) * 4))
        var to = ruler.time(ofBeat: Double(loopFirstBar + bars) * 4)
        // A player that reaches the end stops, so go back just before.
        if songDuration > 0 { to = min(to, songDuration - 0.15) }
        return to - from > 0.5 ? (from, to) : nil
    }

    /// Starts the section at the bar line nearest to what's heard now. Its end stays, if it can.
    func setLoopStart() {
        guard let song, !isRecording else { return }
        let ruler = GridRuler(song), end = loopFirstBar + (loopBars ?? 4)
        let bar = max(ruler.firstBar, Int((ruler.beat(at: songTime) / 4).rounded()))
        loopFirstBar = bar
        loopBars = end > bar ? end - bar : 4
    }

    /// Ends it at the nearest bar line, at least one bar after its start.
    func setLoopEnd() {
        guard let song, !isRecording else { return }
        let bar = Int((GridRuler(song).beat(at: songTime) / 4).rounded())
        if bar <= loopFirstBar { loopFirstBar = max(GridRuler(song).firstBar, bar - 1) }
        loopBars = max(1, bar - loopFirstBar)
    }

    func moveLoop(by bars: Int) {
        guard let song, !isRecording else { return }
        let ruler = GridRuler(song)
        let last = max(ruler.firstBar, Int(ruler.beat(at: max(1, songDuration) - 1) / 4))
        loopFirstBar = min(last, max(ruler.firstBar, loopFirstBar + bars))
        if let loop { seek(to: loop.from) }
    }

    /// Pressing play starts inside the loop.
    func goToLoop() {
        guard isPerforming, !isRecording, let loop, songTime < loop.from - 0.1 || songTime >= loop.to - 0.2 else { return }
        seek(to: loop.from)
        lastPlace = loop.from
    }

    /// Runs 60 times a second while the pads are open.
    private func followLoop() {
        let place = playerPlace
        if let loop, lastPlace < loop.to, place >= loop.to, place < loop.to + 1 {
            // Being a moment late here doesn't matter, because the start is skipped by just as much.
            let start = loop.from + (place - loop.to)
            loopBack(to: start)
            lastPlace = start
        } else {
            lastPlace = place
        }
        finishLoopIfHeard()
    }

    /// The loop is only over when its end has come out of the speaker.
    private func finishLoopIfHeard() {
        guard isWrapDue, let jump = loopJump, ProcessInfo.processInfo.systemUptime - jump.host >= speakerDelay else { return }
        isWrapDue = false
        guard isRecording else { return }
        record { recorder, grid in recorder.wrap(on: &grid) }
        finishTake(isLast: false)
    }

    // MARK: Pads

    /// What the pads are doing to each light. The latest one down wins.
    var playedPads: [UUID: PadAction] {
        var result: [UUID: PadAction] = [:]
        for held in heldPads { for light in held.lights { result[light] = held.action } }
        return result
    }

    func isDown(_ pad: String) -> Bool { heldPads.contains { $0.pad == pad } }

    func pressPad(_ pad: String, _ action: PadAction, lights: [UUID]) {
        if isLatching {
            let wasDown = isDown(pad)
            for i in heldPads.indices { heldPads[i].lights.removeAll(where: lights.contains) }
            heldPads.removeAll { $0.lights.isEmpty || $0.pad == pad }
            if !wasDown { heldPads.append(HeldPad(pad: pad, action: action, lights: lights)) }
        } else {
            heldPads.removeAll { $0.pad == pad }
            heldPads.append(HeldPad(pad: pad, action: action, lights: lights))
        }
        padsChanged()
    }

    func liftPad(_ pad: String) {
        guard !isLatching, isDown(pad) else { return }
        heldPads.removeAll { $0.pad == pad }
        padsChanged()
    }

    func releasePads() {
        guard !heldPads.isEmpty else { return }
        heldPads = []
        padsChanged()
    }

    private func padsChanged() {
        finishLoopIfHeard()
        let time = heardSongTime(), active = playedPads
        if isRecording { record { recorder, grid in recorder.play(active, at: time, on: &grid) } }
        playGrid(at: time)
    }

    // MARK: Recording

    func startRecording() {
        guard isPerforming, !isRecording, showStep == .idle, syncStep == .idle, let song, let grid = song.grid else { return }
        releasePads()
        let ruler = GridRuler(song)
        var from = 0.0, to = max(songDuration, 3600)
        if let loop {
            (from, to) = loop
            // One bar to get ready, if the song has one.
            let ready = max(0, from - 240 / ruler.bpm)
            seek(to: ready)
            lastPlace = ready
        }
        loopRecorder = LoopRecorder(ruler: ruler, from: from, to: to, snap: padSnap)
        recordingBase = grid
        recordingTakes = 0
        didDraw = false
        isRecording = true
        songPlayer.play()
    }

    /// The song plays on, so he can see what he made.
    func stopRecording() {
        guard isRecording else { return }
        finishLoopIfHeard()
        let time = heardSongTime()
        record { recorder, grid in recorder.play([:], at: time, on: &grid) }
        finishTake(isLast: true)
        isRecording = false
        loopRecorder = nil
        recordingBase = nil
        heldPads = []
        playGrid(at: heardSongTime())
    }

    private func record(_ body: (inout LoopRecorder, inout SongGrid) -> Bool) {
        guard var recorder = loopRecorder, var grid = song?.grid else { return }
        let drew = body(&recorder, &grid)
        loopRecorder = recorder
        guard drew else { return }
        // Undo takes back one whole time around.
        if !didDraw { rememberGrid(); didDraw = true }
        changeSong { $0.grid = grid }
    }

    private func finishTake(isLast: Bool) {
        guard let recorder = loopRecorder, let grid = song?.grid, let base = recordingBase else { return }
        if didDraw {
            recordingTakes += 1
            takes.append(Take(number: (takes.map(\.number).max() ?? 0) + 1, firstBar: loopFirstBar, bars: loopBars ?? 0,
                              from: recorder.from, to: recorder.to, grid: grid))
            takes = takes.suffix(30)
            didDraw = false
            if isFreshTakes && !isLast { changeSong { $0.grid = base } }
        } else if isLast && isFreshTakes && recordingTakes > 0, let last = takes.last {
            // Stopping before playing anything keeps the take before.
            changeSong { $0.grid = last.grid }
        }
    }

    /// Takes of the loop that's on screen.
    var loopTakes: [Take] { takes.filter { $0.firstBar == loopFirstBar && $0.bars == loopBars ?? 0 } }

    func use(_ take: Take) {
        guard !isRecording else { return }
        changeGrid { $0.copyStretch(from: take.from, to: take.to, of: take.grid) }
    }

    func isInUse(_ take: Take) -> Bool {
        guard let grid = song?.grid else { return false }
        return grid.isSame(as: take.grid, from: take.from, to: take.to)
    }
}
