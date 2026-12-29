import SwiftUI

extension BlockLook {
    var color: Color { Color(red: red, green: green, blue: blue) }

    /// Whether black text is easier to read on it.
    static func isPale(_ c: [Double]) -> Bool { c[0] * 0.3 + c[1] * 0.6 + c[2] * 0.1 > 0.55 }
}

/// A row for each light, with every color it goes through side by side. Two LEDs at once are one above the other.
struct LightColors: View {
    let rows: [[[[Double]]]]

    var body: some View {
        VStack(spacing: 1) {
            ForEach(0..<rows.count, id: \.self) { r in
                HStack(spacing: 0) {
                    if rows[r].isEmpty { Color.black }
                    ForEach(0..<rows[r].count, id: \.self) { i in leds(rows[r][i]) }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func leds(_ parts: [[Double]]) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<parts.count, id: \.self) { i in Color(red: parts[i][0], green: parts[i][1], blue: parts[i][2]) }
        }
    }
}

extension AppModel {
    /// What each of these lights really does with a look in this song.
    func lightColors(_ look: BlockLook, on lights: [UUID]? = nil) -> [[[[Double]]]] {
        let hasNotes = canFollowTune
        return show.fixtures.filter { lights?.contains($0.id) != false }.map { look.colors(on: $0, hasNotes: hasNotes) }
    }
}

enum GridTool: String, CaseIterable {
    case draw, erase, copy, paste
}

/// A song as a grid. Each light has a track, time runs to the right, and an empty place means the light is off.
struct GridPanel: View {
    @Environment(AppModel.self) private var model
    let song: Song

    @State private var tool = GridTool.draw
    @State private var lookID: UUID?
    @State private var editing: BlockLook?
    @State private var cell = 1.0
    @State private var bars = 4
    @State private var firstBar: Int?
    /// Turns pages while the song plays.
    @State private var isFollowing = true
    @State private var isClearing = false
    @State private var isCopying = false

    private static let nameWidth: CGFloat = 84
    private static let rulerHeight: CGFloat = 30

    /// The chosen look, or the first one if it's gone.
    private var look: BlockLook? { model.show.looks.first { $0.id == lookID } ?? model.show.looks.first }

    var body: some View {
        let ruler = GridRuler(song)
        let first = firstBar ?? ruler.firstBar
        VStack(alignment: .leading, spacing: 10) {
            Timeline(song: song)
            tools(ruler)
            palette
            HStack(alignment: .top, spacing: 6) {
                names
                GeometryReader { geo in
                    let window = GridWindow(ruler: ruler, firstBar: first, bars: bars, size: geo.size)
                    VStack(spacing: 0) {
                        GridRulerView(window: window).frame(height: Self.rulerHeight)
                        GridTracks(song: song, window: window, cell: size(ruler), look: look, tool: $tool)
                    }
                    .overlay(alignment: .topLeading) {
                        GridPlayhead(window: window, isFollowing: isFollowing) { firstBar = $0 }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            pages(ruler, first)
        }
        .sheet(item: $editing, onDismiss: { model.showLightsNow() }) { look in
            LookSheet(look: look) { saved in
                lookID = saved.id
                tool = .draw
            }
        }
        .alert("Clear the whole grid?", isPresented: $isClearing) {
            Button("Clear", role: .destructive) { model.changeGrid { $0 = SongGrid() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can bring it back with Undo until you open another song.")
        }
        .alert("Replace the grid?", isPresented: $isCopying) {
            Button("Replace", role: .destructive) { model.fillGridFromParts() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The song's parts are drawn as blocks, in place of the blocks there now. The parts stay too.")
        }
    }

    private func size(_ ruler: GridRuler) -> Double { ruler.cells.contains(cell) ? cell : ruler.cells.first ?? 4 }

    // MARK: Tools

    private func tools(_ ruler: GridRuler) -> some View {
        let choosing = Picker("Tool", selection: $tool) {
            ForEach(GridTool.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(width: 270)
        let sizing = HStack(spacing: 12) {
            Text(ruler.hasBeat ? "Beats" : "Size").font(.footnote).foregroundStyle(.secondary)
            Picker("Smallest block", selection: Binding(get: { size(ruler) }, set: { cell = $0 })) {
                ForEach(ruler.cells, id: \.self) { beats in Text(cellName(beats, ruler)).tag(beats) }
            }
            .pickerStyle(.segmented)
            .frame(width: 180)
        }
        let undoing = HStack(spacing: 12) {
            Button { model.undoGrid() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(model.gridHistory.isEmpty)
            Button(role: .destructive) { isClearing = true } label: { Image(systemName: "trash") }
                .disabled(song.grid?.blocks.isEmpty != false)
                .accessibilityLabel("Clear the grid")
        }
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { choosing; sizing; Spacer(); undoing }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) { choosing; Spacer(); undoing }
                    sizing
                }
            }
            if let hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
        }
        .buttonStyle(.bordered)
    }

    private var hint: String? {
        switch tool {
        case .draw, .erase: return nil
        case .copy: return "Highlight the blocks you want to copy. Slide up or down to take more than one light. Zoom out for a longer part."
        case .paste:
            guard let clip = model.gridClip else { return "There's nothing to paste yet. Choose Copy first." }
            return clip.fixtures.count == 1 ? "Tap where the copy should start. You can put it on any light, as many times as you like."
                : "Tap where the copy should start. You can paste it as many times as you like."
        }
    }

    private func cellName(_ beats: Double, _ ruler: GridRuler) -> String {
        if ruler.hasBeat { return beats == 0.5 ? "½" : "\(Int(beats))" }
        return beats == 0.5 ? "¼ s" : beats == 1 ? "½ s" : "\(Int(beats / 2)) s"
    }

    private var palette: some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(model.show.looks) { item in
                        Button { lookID = item.id; tool = .draw } label: {
                            HStack(spacing: 8) {
                                LightColors(rows: model.lightColors(item))
                                .frame(width: 36, height: 30)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                Text(item.name).font(.callout).lineLimit(1)
                            }
                            .padding(8)
                            .background(Color.panel, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(tool == .draw && item.id == look?.id ? Color.orange : Color.clear, lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button("Edit look") { editing = look }.disabled(look == nil)
            Button { editing = BlockLook(name: "Look \(model.show.looks.count + 1)", red: 1, green: 0.35, blue: 0) } label: {
                Label("New look", systemImage: "plus")
            }
        }
        .buttonStyle(.bordered)
    }

    private var names: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: Self.rulerHeight)
            ForEach(model.show.fixtures) { light in
                Text(light.name).font(.callout.bold()).lineLimit(2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .frame(width: Self.nameWidth)
    }

    // MARK: Moving around

    private func pages(_ ruler: GridRuler, _ first: Int) -> some View {
        let last = max(ruler.firstBar, Int(ruler.beat(at: max(1, model.songDuration) - 0.1) / 4))
        let from = max(0, ruler.time(ofBeat: Double(first) * 4)), to = ruler.time(ofBeat: Double(first + bars) * 4)
        let moving = HStack {
            Button { turn(to: first - bars, ruler, last) } label: { Image(systemName: "chevron.left") }
                .disabled(first <= ruler.firstBar).accessibilityLabel("Earlier")
            Text("Bars \(first - ruler.firstBar + 1) to \(first - ruler.firstBar + bars)").font(.callout).monospacedDigit()
            Button { turn(to: first + bars, ruler, last) } label: { Image(systemName: "chevron.right") }
                .disabled(first + bars > last).accessibilityLabel("Later")
            Button { bars = max(1, bars / 2) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(bars <= 1).accessibilityLabel("Zoom in")
            Button { bars = min(32, bars * 2) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(bars >= 32).accessibilityLabel("Zoom out")
            Button { isFollowing.toggle() } label: {
                Label("Follow song", systemImage: isFollowing ? "checkmark.circle.fill" : "circle")
            }
        }
        let copying = HStack {
            if model.canFillGrid {
                Button("Start over from parts") {
                    if song.grid?.blocks.isEmpty == false { isCopying = true } else { model.fillGridFromParts() }
                }
            }
            Button { model.changeGrid { $0.repeatStretch(from: from, to: to) }; turn(to: first + bars, ruler, last) } label: {
                Label("Repeat these bars", systemImage: "repeat")
            }
            .disabled(first + bars > last)
        }
        return ViewThatFits(in: .horizontal) {
            HStack { moving; Spacer(); copying }
            VStack(alignment: .leading) { moving; copying }
        }
        .buttonStyle(.bordered)
    }

    private func turn(to bar: Int, _ ruler: GridRuler, _ last: Int) {
        firstBar = min(last, max(ruler.firstBar, bar))
        isFollowing = false
    }
}

/// The stretch of the song that's on screen.
struct GridWindow {
    let ruler: GridRuler
    let firstBar: Int
    let bars: Int
    let size: CGSize

    var beatWidth: CGFloat { max(1, size.width) / CGFloat(bars * 4) }

    func x(_ time: Double) -> CGFloat { CGFloat(ruler.beat(at: time) - Double(firstBar) * 4) * beatWidth }

    func time(_ x: CGFloat) -> Double {
        let inside = min(max(0, x), max(1, size.width) - 1)
        return max(0, ruler.time(ofBeat: Double(firstBar) * 4 + Double(inside / beatWidth)))
    }
}

/// Bar numbers. Touching one goes to that place in the song.
struct GridRulerView: View {
    @Environment(AppModel.self) private var model
    let window: GridWindow

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: size.height)), with: .color(Color.panel))
            // Every number would be too tight when zoomed out.
            let every = window.bars > 16 ? 4 : window.bars > 8 ? 2 : 1
            for i in stride(from: 0, to: window.bars, by: every) {
                let number = window.firstBar - window.ruler.firstBar + i + 1
                let x = CGFloat(i * 4) * window.beatWidth + 6
                context.draw(Text("\(number)").font(.caption.bold()), at: CGPoint(x: x, y: size.height / 2), anchor: .leading)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onEnded { drag in model.seek(to: window.time(drag.location.x)) })
        .accessibilityLabel("Bar numbers")
    }
}

struct GridTracks: View {
    @Environment(AppModel.self) private var model
    let song: Song
    let window: GridWindow
    let cell: Double
    let look: BlockLook?
    @Binding var tool: GridTool
    /// What the finger has covered so far.
    @State private var draft: Draft?

    /// `track` is where the finger began, and `lastTrack` where it is.
    private struct Draft { var track: Int, lastTrack: Int, from: Double, to: Double }

    var body: some View {
        let lights = model.show.fixtures
        let looks = Dictionary(uniqueKeysWithValues: model.show.looks.map { ($0.id, $0) })
        GeometryReader { geo in
            let height = geo.size.height / CGFloat(max(1, lights.count))
            Canvas { context, size in
                context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: size.height)), with: .color(Color.well))
                lines(context, size, tracks: lights.count, height: height)
                for block in song.grid?.blocks ?? [] {
                    guard let track = lights.firstIndex(where: { $0.id == block.fixtureID }) else { continue }
                    guard looks[block.lookID]?.keepsOff(block.fixtureID) != true else { continue }
                    let left = window.x(block.start), right = window.x(block.end)
                    guard right > 0, left < size.width else { continue }
                    draw(context, looks[block.lookID], from: max(0, left), to: min(size.width, right), track: track, height: height)
                }
                if let draft { preview(context, size, draft, lights, looks, height) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in draft = covered(drag, height, lights.count) }
                .onEnded { drag in
                    draft = nil
                    guard !lights.isEmpty else { return }
                    finish(covered(drag, height, lights.count), lights)
                })
        }
        .accessibilityLabel("Light tracks")
    }

    private func finish(_ new: Draft, _ lights: [Fixture]) {
        let light = lights[new.track].id
        switch tool {
        case .draw:
            if let look { model.changeGrid { $0.draw(look, on: light, of: lights.map(\.id), from: new.from, to: new.to) } }
        case .erase:
            model.changeGrid { $0.erase(light, from: new.from, to: new.to) }
        case .copy:
            model.gridClip = song.grid?.copy(tracks(new).map { lights[$0].id }, from: new.from, to: new.to)
            if model.gridClip != nil { tool = .paste }
        case .paste:
            if let clip = model.gridClip { model.changeGrid { $0.paste(clip, at: new.from, on: lights[new.lastTrack].id) } }
        }
    }

    private func tracks(_ d: Draft) -> ClosedRange<Int> { min(d.track, d.lastTrack)...max(d.track, d.lastTrack) }

    /// Shows what lifting the finger will do.
    private func preview(_ context: GraphicsContext, _ size: CGSize, _ draft: Draft, _ lights: [Fixture], _ looks: [UUID: BlockLook], _ height: CGFloat) {
        func box(_ from: Double, _ to: Double, _ tracks: ClosedRange<Int>) -> CGRect {
            let left = max(0, window.x(from)), right = min(size.width, window.x(to))
            return CGRect(x: left, y: CGFloat(tracks.lowerBound) * height, width: max(1, right - left), height: CGFloat(tracks.count) * height)
        }
        let one = box(draft.from, draft.to, draft.track...draft.track)
        switch tool {
        case .draw:
            guard let look, look.offLights != nil else {
                draw(context, look, from: one.minX, to: one.maxX, track: draft.track, height: height)
                return
            }
            for (track, light) in lights.enumerated() {
                context.fill(Path(box(draft.from, draft.to, track...track)), with: .color(Color.black.opacity(0.7)))
                if !look.keepsOff(light.id) { draw(context, look, from: one.minX, to: one.maxX, track: track, height: height) }
            }
        case .erase:
            context.fill(Path(one), with: .color(Color.black.opacity(0.7)))
        case .copy:
            let place = box(draft.from, draft.to, tracks(draft))
            // Like a highlighter pen.
            context.fill(Path(place), with: .color(Color.yellow.opacity(0.4)))
            context.stroke(Path(place), with: .color(Color.yellow), lineWidth: 4)
        case .paste:
            guard let clip = model.gridClip else { return }
            let new = clip.placed(at: draft.from, on: lights.indices.contains(draft.lastTrack) ? lights[draft.lastTrack].id : nil)
            for (track, light) in lights.enumerated() where new.fixtures.contains(light.id) {
                let place = box(draft.from, draft.from + clip.length, track...track)
                context.fill(Path(place), with: .color(Color.black))
                for b in new.blocks where b.fixtureID == light.id && window.x(b.start) < size.width {
                    draw(context, looks[b.lookID], from: max(0, window.x(b.start)), to: min(size.width, window.x(b.end)), track: track, height: height)
                }
                context.stroke(Path(place), with: .color(Color.orange), lineWidth: 4)
            }
        }
    }

    /// Drawing stays on the track where it began, so a slanted finger doesn't matter. Pasting follows the finger.
    private func covered(_ drag: DragGesture.Value, _ height: CGFloat, _ tracks: Int) -> Draft {
        func track(_ y: CGFloat) -> Int { min(max(0, tracks - 1), max(0, Int(y / max(1, height)))) }
        let start = tool == .paste ? drag.location.x : drag.startLocation.x
        let cells = window.ruler.snap(window.time(start), window.time(drag.location.x), cell: cell)
        return Draft(track: track(drag.startLocation.y), lastTrack: track(drag.location.y), from: cells.from, to: cells.to)
    }

    private func lines(_ context: GraphicsContext, _ size: CGSize, tracks: Int, height: CGFloat) {
        for beat in 0..<(window.bars * 4) {
            let isBar = beat % 4 == 0
            // Single beats would only be a blur when zoomed out.
            if !isBar && window.bars > 8 { continue }
            let line = CGRect(x: CGFloat(beat) * window.beatWidth, y: 0, width: isBar ? 2 : 1, height: size.height)
            context.fill(Path(line), with: .color(Color.white.opacity(isBar ? 0.3 : 0.1)))
        }
        for track in 1..<max(2, tracks) {
            context.fill(Path(CGRect(x: 0, y: CGFloat(track) * height, width: size.width, height: 1)), with: .color(Color.black))
        }
    }

    private func draw(_ context: GraphicsContext, _ look: BlockLook?, from: CGFloat, to: CGFloat, track: Int, height: CGFloat) {
        guard let look else { return }
        guard model.show.fixtures.indices.contains(track) else { return }
        let light = model.show.fixtures[track], colors = look.colors(on: light, hasNotes: model.canFollowTune)
        guard let first = colors.first?.first else { return }
        let box = CGRect(x: from + 1, y: CGFloat(track) * height + 3, width: max(2, to - from - 2), height: max(2, height - 6))
        // Lights with fixed colors can't be dimmed.
        let strength = light.profile.hasColor ? 0.35 + look.level * 0.55 : 0.9
        let isPlain = colors.count == 1 && colors[0].count == 1
        var inside = context
        inside.clip(to: Path(roundedRect: box, cornerRadius: 5))
        // A very short block only has room for the first few colors.
        let shown = colors.prefix(max(1, Int(box.width / 3))), wide = box.width / CGFloat(shown.count)
        for (i, leds) in shown.enumerated() {
            let tall = box.height / CGFloat(leds.count)
            for (j, c) in leds.enumerated() {
                let place = CGRect(x: box.minX + CGFloat(i) * wide, y: box.minY + CGFloat(j) * tall, width: wide, height: tall)
                inside.fill(Path(place), with: .color(Color(red: c[0], green: c[1], blue: c[2]).opacity(strength)))
            }
        }
        guard box.width > 44, box.height > 22 else { return }
        let label = CGRect(x: box.minX + 6, y: box.minY + 4, width: box.width - 10, height: 18)
        if !isPlain {
            inside.fill(Path(CGRect(x: box.minX, y: box.minY, width: box.width, height: 22)), with: .color(Color.black.opacity(0.6)))
        }
        context.draw(Text(look.name).font(.caption.bold()).foregroundStyle(isPlain && BlockLook.isPale(first) ? Color.black : Color.white), in: label)
    }
}

/// The line that shows where the song is. It's a view of its own, so the grid isn't redrawn as it moves.
struct GridPlayhead: View {
    @Environment(AppModel.self) private var model
    let window: GridWindow
    let isFollowing: Bool
    let turnPage: (Int) -> Void

    var body: some View {
        let x = window.x(model.songTime)
        Color.white
            .frame(width: 3)
            .offset(x: x)
            .opacity(x >= 0 && x < window.size.width ? 1 : 0)
            .allowsHitTesting(false)
            .onChange(of: model.songTime) { follow() }
    }

    private func follow() {
        guard isFollowing else { return }
        let bar = Int((window.ruler.beat(at: model.songTime) / 4 + 1e-6).rounded(.down))
        guard bar < window.firstBar || bar >= window.firstBar + window.bars else { return }
        // Pages always start in the same places.
        let pages = (Double(bar - window.ruler.firstBar) / Double(window.bars)).rounded(.down)
        turnPage(window.ruler.firstBar + max(0, Int(pages)) * window.bars)
    }
}

/// Makes or changes a look, showing it on the real lights.
private struct LookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var look: BlockLook
    let onSave: (BlockLook) -> Void

    private static let motions: [(BlockLook.Motion, String)] = [
        (.steady, "Steady"), (.beat, "Beat"), (.slow, "Slow"), (.rainbow, "Rainbow"),
    ]

    private var isNew: Bool { !model.show.looks.contains { $0.id == look.id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        TextField("Name", text: $look.name).font(.title3)
                        LightColors(rows: model.lightColors(look))
                            .frame(width: 72, height: 45)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    lightSwitches
                    colors
                    Fader(label: "Bright", value: look.level) { look.level = max(0.05, $0) }
                    Picker("Movement", selection: $look.motion) {
                        ForEach(Self.motions, id: \.0) { motion, name in Text(name).tag(motion) }
                    }
                    .pickerStyle(.segmented)
                    Text("Beat, Slow and Rainbow work on the pars. The Kinta can't fade, so draw short blocks to make it blink.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if model.show.fixtures.contains(where: { $0.profile.id == FixtureProfile.miniKinta.id }) { kintaColors }
                    Text("Kinta spin").font(.headline)
                    Picker("Kinta spin", selection: $look.spin) {
                        ForEach(["Stop", "Slow", "Medium", "Fast"], id: \.self) { Text($0).tag($0) }
                        if model.canFollowTune || look.turnsWithNotes { Text("With notes").tag(BlockLook.turnsWithNotes) }
                    }
                    .pickerStyle(.segmented)
                    if look.turnsWithNotes {
                        Text("High notes turn the Kinta one way, and low notes turn it back. It keeps gliding in between.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.canFollowTune || look.followsTune { Toggle("Notes change the Kinta's color", isOn: $look.followsTune) }
                    if look.followsTune || look.turnsWithNotes {
                        Text("Kinta speed").font(.headline)
                        Picker("Kinta speed", selection: $look.kintaSpeed) {
                            ForEach(KintaSpeed.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                        }
                        .pickerStyle(.segmented)
                        Text("Slow holds each color for a while. Fast changes on every note and turns further. Wild chases through the colors without waiting for notes, with short bursts of blinks.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !isNew {
                        Button("Delete look", role: .destructive) { model.deleteLook(look.id); dismiss() }
                            .buttonStyle(.bordered)
                            .disabled(model.show.looks.count < 2)
                        Text("Changes show up in every block that uses this look. Deleting it removes those blocks from all songs.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle(isNew ? "New look" : "Edit look")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if look.name.isEmpty { look.name = "Look" }
                        model.saveLook(look)
                        onSave(look)
                        dismiss()
                    }
                }
            }
        }
        .onAppear { model.tryLook(look) }
        .onChange(of: look) { model.tryLook(look) }
        .onChange(of: look.followsTune) {
            // Without the notes it holds one color.
            if !look.followsTune, let first = look.kintaColors?.first { look.kintaColors = [first] }
        }
    }

    /// Which lights are on, in any combination.
    private var lightSwitches: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Which lights").font(.headline)
            Picker("Which lights", selection: Binding(get: { look.offLights != nil }, set: { look.offLights = $0 ? look.offLights ?? [] : nil })) {
                Text("The row I draw on").tag(false)
                Text("I'll choose").tag(true)
            }
            .pickerStyle(.segmented)
            if look.offLights != nil {
                HStack(spacing: 8) {
                    ForEach(model.show.fixtures) { light in
                        let isOn = !look.keepsOff(light.id)
                        Button { flip(light.id) } label: {
                            VStack(spacing: 4) {
                                Image(systemName: isOn ? "lightbulb.fill" : "lightbulb.slash").font(.title2)
                                Text(light.name).font(.callout.bold()).lineLimit(1)
                                Text(isOn ? "On" : "Off").font(.caption)
                            }
                            .frame(maxWidth: .infinity, minHeight: 84)
                            .foregroundStyle(isOn ? Color.black : Color.white)
                            .background(isOn ? Color.orange : Color.well, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(light.name), \(isOn ? "on" : "off")")
                    }
                }
                Text("Draw this look on any row. It turns these lights on and the others off, all at once.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func flip(_ light: UUID) {
        var off = look.offLights ?? []
        if let i = off.firstIndex(of: light) { off.remove(at: i) } else { off.append(light) }
        look.offLights = off
    }

    /// The Kinta's own colors and mixes, by name. It holds one, or goes through several with the notes.
    /// What the Kinta makes of the main color, since it only has 14.
    private var closest: [[Double]] {
        var plain = look
        plain.kintaColors = nil
        plain.offLights = nil
        let kinta = model.show.fixtures.first { $0.profile.id == FixtureProfile.miniKinta.id }
        let colors = kinta.map { plain.colors(on: $0, hasNotes: model.canFollowTune) } ?? []
        // Several are shown side by side, one LED color each.
        return colors.count > 1 ? colors.map { $0[0] } : colors.first ?? [[look.red, look.green, look.blue]]
    }

    private var kintaColors: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Kinta color").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                kintaButton(look.followsTune ? "Usual colors" : "Closest to above", closest, isOn: look.kintaColors == nil) {
                    look.kintaColors = nil
                }
                ForEach(KintaColor.all) { color in
                    kintaButton(color.name, color.parts, isOn: look.kintaColors?.contains(color.id) == true) { look.tapKintaColor(color.id) }
                }
            }
            Text(look.followsTune ? "Tap as many as you like. The Kinta goes to the next one with each note, in the order you tapped them."
                 : "Tap a color for the Kinta. The pars keep the color at the top.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func kintaButton(_ name: String, _ parts: [[Double]], isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    ForEach(0..<parts.count, id: \.self) { i in Color(red: parts[i][0], green: parts[i][1], blue: parts[i][2]) }
                }
                .frame(height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isOn ? Color.orange : Color.clear, lineWidth: 4))
                Text(name).font(.caption).lineLimit(2).foregroundStyle(isOn ? Color.orange : Color.white)
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .top)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "\(name), on" : "\(name), off")
    }

    private var colors: some View {
        let hs = ColorMath.hueSaturation(r: look.red, g: look.green, b: look.blue)
        return VStack(spacing: 8) {
            TouchPad(label: "Hue and saturation", x: hs.hue, y: 1 - hs.saturation) { x, y in
                let c = ColorMath.rgb(hue: min(x, 0.999), saturation: 1 - y)
                pick(c.r, c.g, c.b)
            } background: {
                ZStack {
                    LinearGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) },
                                   startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .bottom)
                }
            }
            .frame(height: 130)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(Setup.colors, id: \.name) { s in
                    Button { pick(s.r, s.g, s.b) } label: {
                        RoundedRectangle(cornerRadius: 8).fill(Color(red: s.r, green: s.g, blue: s.b)).frame(height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(s.name)
                }
            }
        }
    }

    private func pick(_ r: Double, _ g: Double, _ b: Double) { (look.red, look.green, look.blue) = (r, g, b) }
}
