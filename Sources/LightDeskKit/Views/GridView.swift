import SwiftUI

extension BlockLook {
    var color: Color { Color(red: red, green: green, blue: blue) }

    /// How it looks on one light, since the Kinta can have a color of its own.
    func shown(on light: Fixture?) -> (color: Color, isPale: Bool) {
        let c = rgb(on: light)
        return (Color(red: c[0], green: c[1], blue: c[2]), c[0] * 0.3 + c[1] * 0.6 + c[2] * 0.1 > 0.55)
    }
}

/// A song as a grid. Each light has a track, time runs to the right, and an empty place means the light is off.
struct GridPanel: View {
    @Environment(AppModel.self) private var model
    let song: Song

    @State private var isErasing = false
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
                        GridTracks(song: song, window: window, cell: size(ruler), look: isErasing ? nil : look, isErasing: isErasing)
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
                isErasing = false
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
        HStack(spacing: 12) {
            Picker("Tool", selection: $isErasing) {
                Text("Draw").tag(false)
                Text("Erase").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 150)
            Text(ruler.hasBeat ? "Beats" : "Size").font(.footnote).foregroundStyle(.secondary)
            Picker("Smallest block", selection: Binding(get: { size(ruler) }, set: { cell = $0 })) {
                ForEach(ruler.cells, id: \.self) { beats in Text(cellName(beats, ruler)).tag(beats) }
            }
            .pickerStyle(.segmented)
            .frame(width: 180)
            Spacer()
            Button { model.undoGrid() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(model.gridHistory.isEmpty)
            Button(role: .destructive) { isClearing = true } label: { Image(systemName: "trash") }
                .disabled(song.grid?.blocks.isEmpty != false)
                .accessibilityLabel("Clear the grid")
        }
        .buttonStyle(.bordered)
    }

    private func cellName(_ beats: Double, _ ruler: GridRuler) -> String {
        if ruler.hasBeat { return beats == 0.5 ? "½" : "\(Int(beats))" }
        return beats == 0.5 ? "¼ s" : beats == 1 ? "½ s" : "\(Int(beats / 2)) s"
    }

    private var palette: some View {
        let kinta = model.show.fixtures.first { $0.profile.id == FixtureProfile.miniKinta.id }
        return HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(model.show.looks) { item in
                        Button { lookID = item.id; isErasing = false } label: {
                            HStack(spacing: 8) {
                                HStack(spacing: 0) {
                                    item.color
                                    if item.kintaColors != nil { item.shown(on: kinta).color }
                                }
                                .frame(width: 24, height: 24)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                Text(item.name).font(.callout).lineLimit(1)
                            }
                            .padding(8)
                            .background(Color.panel, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(!isErasing && item.id == look?.id ? Color.orange : Color.clear, lineWidth: 3))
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
                Button("Copy from parts") {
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
    let isErasing: Bool
    /// What the finger has covered so far.
    @State private var draft: Draft?

    private struct Draft { var track: Int, from: Double, to: Double }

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
                    let left = window.x(block.start), right = window.x(block.end)
                    guard right > 0, left < size.width else { continue }
                    draw(context, looks[block.lookID], from: max(0, left), to: min(size.width, right), track: track, height: height)
                }
                if let draft {
                    let left = max(0, window.x(draft.from)), right = min(size.width, window.x(draft.to))
                    if isErasing {
                        let place = CGRect(x: left, y: CGFloat(draft.track) * height, width: max(1, right - left), height: height)
                        context.fill(Path(place), with: .color(Color.black.opacity(0.7)))
                    } else {
                        draw(context, look, from: left, to: right, track: draft.track, height: height)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in draft = covered(drag, height, lights.count) }
                .onEnded { drag in
                    draft = nil
                    guard !lights.isEmpty else { return }
                    let new = covered(drag, height, lights.count), light = lights[new.track].id
                    if isErasing {
                        model.changeGrid { $0.erase(light, from: new.from, to: new.to) }
                    } else if let look {
                        model.changeGrid { $0.paint(look.id, on: light, from: new.from, to: new.to) }
                    }
                })
        }
        .accessibilityLabel("Light tracks")
    }

    /// A drag stays on the track where it began, so a slanted finger doesn't matter.
    private func covered(_ drag: DragGesture.Value, _ height: CGFloat, _ tracks: Int) -> Draft {
        let track = min(max(0, tracks - 1), max(0, Int(drag.startLocation.y / max(1, height))))
        let cells = window.ruler.snap(window.time(drag.startLocation.x), window.time(drag.location.x), cell: cell)
        return Draft(track: track, from: cells.from, to: cells.to)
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
        let shown = look.shown(on: model.show.fixtures.indices.contains(track) ? model.show.fixtures[track] : nil)
        let box = CGRect(x: from + 1, y: CGFloat(track) * height + 3, width: max(2, to - from - 2), height: max(2, height - 6))
        context.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(shown.color.opacity(0.35 + look.level * 0.55)))
        guard box.width > 44, box.height > 22 else { return }
        let label = CGRect(x: box.minX + 6, y: box.minY + 4, width: box.width - 10, height: 18)
        context.draw(Text(look.name).font(.caption.bold()).foregroundStyle(shown.isPale ? Color.black : Color.white), in: label)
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
                    TextField("Name", text: $look.name).font(.title3)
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

    /// The Kinta's own colors and mixes, by name. It holds one, or goes through several with the notes.
    private var kintaColors: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Kinta color").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                kintaButton(look.followsTune ? "Usual colors" : "Same as above", [[look.red, look.green, look.blue]], isOn: look.kintaColors == nil) {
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
