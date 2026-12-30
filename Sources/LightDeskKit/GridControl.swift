import Foundation

/// Drawing a song as blocks, one track for each light.
extension AppModel {
    /// A grid to go back to, with the looks it needs.
    struct GridStep {
        var grid: SongGrid
        var looks: [BlockLook]
    }

    var isGridOn: Bool { song?.grid?.isOn == true }

    /// Chooses whether the grid or the song's parts run the lights.
    func setGrid(on: Bool) {
        guard let song, on != isGridOn else { return }
        let isFirstTime = song.grid == nil
        changeSong { song in
            if song.grid == nil { song.grid = SongGrid() }
            song.grid?.isOn = on
        }
        if on && isFirstTime && canFillGrid { fillGridFromParts(); gridHistory = [] }
        showLightsNow()
    }

    /// Parts can be drawn once the song's length is known.
    var canFillGrid: Bool {
        gridLength > 0 && song?.sections.contains { $0.sceneID != nil || $0.trick != nil } == true
    }

    /// A video's length may not be known yet, but a song that was heard has an end.
    private var gridLength: Double { max(songDuration, song?.analysis?.end ?? 0) }

    func fillGridFromParts() {
        guard let song, canFillGrid else { return }
        // Looks from the last fill go, unless he changed them or draws with them in another song.
        let elsewhere = Set(show.songs.filter { $0.id != song.id }.flatMap { $0.grid?.blocks ?? [] }.map(\.lookID))
        let stale = (song.madeLooks ?? []).filter { !elsewhere.contains($0.id) }
        var looks = show.looks.filter { !stale.contains($0) }
        let kept = Set(looks.map(\.id))
        let new = SongGrid.from(song, show: state.show, length: gridLength, looks: &looks)
        rememberGrid()
        let made = looks.filter { !kept.contains($0.id) }
        edit { $0.show.looks = looks }
        changeSong { $0.grid = new; $0.madeLooks = made }
        showLightsNow()
    }

    func changeGrid(_ body: (inout SongGrid) -> Void) {
        guard let old = song?.grid else { return }
        var new = old
        body(&new)
        guard new != old else { return }
        rememberGrid()
        changeSong { $0.grid = new }
        showLightsNow()
    }

    func rememberGrid() {
        guard let grid = song?.grid else { return }
        let used = Set(grid.blocks.map(\.lookID))
        gridHistory = gridHistory.suffix(49) + [GridStep(grid: grid, looks: show.looks.filter { used.contains($0.id) })]
    }

    func undoGrid() {
        guard var last = gridHistory.popLast() else { return }
        last.grid.isOn = true
        let known = Set(show.looks.map(\.id)), missing = last.looks.filter { !known.contains($0.id) }
        if !missing.isEmpty { edit { $0.show.looks += missing } }
        changeSong { $0.grid = last.grid }
        showLightsNow()
    }

    // MARK: Looks

    func saveLook(_ look: BlockLook) {
        edit { state in
            if let i = state.show.looks.firstIndex(where: { $0.id == look.id }) {
                state.show.looks[i] = look
            } else {
                state.show.looks.append(look)
            }
        }
    }

    /// Also takes its blocks out of every song.
    func deleteLook(_ id: UUID) {
        gridHistory = []
        edit { state in
            state.show.looks.removeAll { $0.id == id }
            for i in state.show.songs.indices { state.show.songs[i].grid?.removeLook(id) }
        }
    }

    /// Shows a look on every light while it's being made.
    func tryLook(_ look: BlockLook) {
        edit { state in for light in state.show.fixtures { state.wear(look.keepsOff(light.id) ? nil : look, on: light.id) } }
        wornLooks = nil
    }

    // MARK: Playing

    /// Puts the lights as they should be at this place in the song.
    func showLightsNow() {
        wornLooks = nil
        if isGridOn { playGrid(at: heardSongTime()) }
    }

    /// Works out the safe version only when the drawing or a look changed.
    private func safeGrid(_ grid: SongGrid) -> FlashGuard {
        if let safe, safe.grid == grid, safe.looks == show.looks { return safe.guarded }
        let looks = Dictionary(show.looks.map { ($0.id, $0) }) { first, _ in first }
        let new = FlashGuard(grid) { looks[$0.lookID]?.keepsOff($0.fixtureID) != false }
        safe = (grid, show.looks, new)
        return new
    }

    /// Keeps blocks on time, because the rest of the screen's work is done less often.
    func followGrid() {
        guard isGridOn, isSongPlaying, wornLooks != nil else { return }
        playGrid(at: gridTime)
    }

    /// Half a step early on average is closer than always being late.
    var gridTime: Double { heardSongTime() + 0.0125 }

    /// Changes only the lights whose look is different from before.
    func playGrid(at time: Double) {
        guard let grid = song?.grid else { return }
        var looks: [UUID: BlockLook] = [:]
        for (light, id) in safeGrid(grid).looks(at: time) { looks[light] = show.looks.first { $0.id == id } }
        // Pads win over the drawing.
        for (light, action) in playedPads {
            if case .look(let id) = action { looks[light] = show.looks.first { $0.id == id } } else { looks[light] = nil }
        }
        for (light, look) in looks where look.keepsOff(light) { looks[light] = nil }
        let old = wornLooks
        if let old, old == looks { return }
        wornLooks = looks
        edit { state in
            for light in state.show.fixtures where old == nil || old?[light.id] != looks[light.id] {
                state.wear(looks[light.id], on: light.id)
            }
        }
    }
}
