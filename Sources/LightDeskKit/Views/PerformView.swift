import SwiftUI

/// Record, loop and pad settings, next to the video.
struct PerformControls: View {
    @Environment(AppModel.self) private var model
    let song: Song

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            Button { model.isRecording ? model.stopRecording() : model.startRecording() } label: {
                Label(model.isRecording ? "Stop recording" : "Record", systemImage: model.isRecording ? "stop.fill" : "record.circle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .tint(.red)
            .disabled(model.isFileMissing)
            Button { model.playOrPause() } label: {
                Image(systemName: model.isSongPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 60, height: 44)
            }
            .disabled(model.isRecording)
            .accessibilityLabel(model.isSongPlaying ? "Pause" : "Play")
            Button { model.undoGrid() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 30, height: 44) }
                .disabled(model.isRecording || model.gridHistory.isEmpty)
                .accessibilityLabel("Undo")
        }
        .buttonStyle(.borderedProminent)
        HStack {
            Text("Section").font(.footnote).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Button { model.setLoopStart() } label: { Text("Set start").frame(maxWidth: .infinity) }
            Button { model.setLoopEnd() } label: { Text("Set end").frame(maxWidth: .infinity) }
            Toggle("Repeat", isOn: Binding(get: { model.loopBars != nil }, set: { model.loopBars = $0 ? 4 : nil })).frame(width: 125)
        }
        .buttonStyle(.bordered)
        .disabled(model.isRecording)
        row("Each time") {
            Picker("Each time", selection: $model.isFreshTakes) {
                Text("Adds a layer").tag(false)
                Text("New take").tag(true)
            }
        }
        row("Pads") {
            Picker("Pads", selection: Binding(get: { model.isLatching }, set: { model.releasePads(); model.isLatching = $0 })) {
                Text("Hold").tag(false)
                Text("Tap on, tap off").tag(true)
            }
        }
        row("Snap") {
            Picker("Snap", selection: $model.padSnap) {
                Text("None").tag(Double?.none)
                Text("½ beat").tag(Double?.some(0.5))
                Text("1 beat").tag(Double?.some(1))
            }
        }
    }

    private func row<P: View>(_ name: String, @ViewBuilder picker: () -> P) -> some View {
        HStack {
            Text(name).font(.footnote).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            picker().pickerStyle(.segmented)
        }
        .disabled(model.isRecording)
    }
}

/// The loop as a small grid, its takes, and a pad for every look on every light.
struct PadsPanel: View {
    @Environment(AppModel.self) private var model
    let song: Song
    @State private var page = 0

    private static let nameWidth: CGFloat = 84

    var body: some View {
        let ruler = GridRuler(song)
        let bars = model.loopBars ?? 4
        VStack(alignment: .leading, spacing: 10) {
            Timeline(song: song)
            HStack {
                Button { model.moveLoop(by: -bars) } label: { Image(systemName: "chevron.left") }
                    .disabled(model.isRecording || model.loopFirstBar <= ruler.firstBar).accessibilityLabel("Earlier bars")
                Text("Bars \(model.loopFirstBar - ruler.firstBar + 1) to \(model.loopFirstBar - ruler.firstBar + bars)")
                    .font(.callout).monospacedDigit()
                Button { model.moveLoop(by: bars) } label: { Image(systemName: "chevron.right") }
                    .disabled(model.isRecording).accessibilityLabel("Later bars")
                PerformHint(ruler: ruler)
                Spacer()
                ForEach(model.loopTakes.suffix(5)) { take in
                    Button("Take \(take.number)") { model.use(take) }
                        .tint(model.isInUse(take) ? Color.orange : Color.white)
                        .disabled(model.isRecording)
                }
            }
            .buttonStyle(.bordered)
            GeometryReader { geo in
                let window = GridWindow(ruler: ruler, firstBar: model.loopFirstBar, bars: bars,
                                        size: CGSize(width: geo.size.width - Self.nameWidth, height: geo.size.height))
                VStack(spacing: 0) {
                    GridRulerView(window: window).frame(height: 22)
                    GridTracks(song: song, window: window, cell: 1, look: nil, tool: .constant(.draw)).allowsHitTesting(false)
                }
                .overlay(alignment: .topLeading) { GridPlayhead(window: window, isFollowing: false) { _ in } }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.leading, Self.nameWidth)
            }
            .frame(height: 100)
            pads
        }
    }

    private var pads: some View {
        GeometryReader { geo in
            // One column for names, one for Off, and as many looks as fit. The rest are on further pages.
            let count = max(1, Int((geo.size.width - Self.nameWidth) / 88) - 1)
            let looks = model.show.looks
            let pages = max(1, (looks.count + count - 1) / count)
            let shown = Array(looks.dropFirst(min(page, pages - 1) * count).prefix(count))
            VStack(spacing: 6) {
                ForEach(model.show.fixtures) { light in padRow(light.name, light.id.uuidString, [light.id], shown, count) }
                HStack(spacing: 6) {
                    padRow("All lights", "all", model.show.fixtures.map(\.id), shown, count)
                }
                if pages > 1 {
                    Button("More looks, page \(min(page, pages - 1) + 1) of \(pages)") { page = (min(page, pages - 1) + 1) % pages }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func padRow(_ name: String, _ row: String, _ lights: [UUID], _ looks: [BlockLook], _ count: Int) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.callout.bold()).lineLimit(2).frame(width: Self.nameWidth - 6, alignment: .leading)
            Pad(id: row + "off", name: "Off", colors: [[]], action: .off, lights: lights)
            ForEach(looks) { look in
                Pad(id: row + look.id.uuidString, name: look.name, colors: model.lightColors(look, on: lights), action: .look(look.id), lights: lights)
            }
            // Keeps pads the same size on a page that isn't full.
            ForEach(0..<max(0, count - looks.count), id: \.self) { _ in Color.clear }
        }
    }
}

/// Says when to start. It's a view of its own because the time changes all the while.
private struct PerformHint: View {
    @Environment(AppModel.self) private var model
    let ruler: GridRuler

    var body: some View {
        if model.isRecording, let loop = model.loop, model.songTime < loop.from - 0.05 {
            Label("Get ready", systemImage: "hourglass").foregroundStyle(.yellow)
        } else if model.isRecording {
            Label("Recording", systemImage: "record.circle").foregroundStyle(.red)
        } else if !ruler.hasBeat {
            Text("Play the song and tap BPM on the beat, so the section fits.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct Pad: View {
    @Environment(AppModel.self) private var model
    let id: String
    let name: String
    /// For each light, the colors it goes through.
    let colors: [[[[Double]]]]
    let action: PadAction
    let lights: [UUID]
    /// Goes back to false even if the iPad interrupts the touch, so a pad can't get stuck.
    @GestureState private var isTouched = false

    var body: some View {
        let isDown = model.isDown(id)
        LightColors(rows: colors)
            .opacity(isDown ? 1 : 0.45)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(Text(name).font(.caption.bold()).foregroundStyle(Color.white).lineLimit(2)
                .padding(4).background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 5)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isDown ? Color.white : Color.white.opacity(0.25), lineWidth: isDown ? 4 : 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($isTouched) { _, touched, _ in touched = true })
            .onChange(of: isTouched) { _, touched in
                if touched { model.pressPad(id, action, lights: lights) } else { model.liftPad(id) }
            }
            .onDisappear { model.liftPad(id) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityAddTraits(isDown ? [.isButton, .isSelected] : .isButton)
    }
}
