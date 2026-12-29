import SwiftUI

enum DeskPage: String, CaseIterable, Identifiable {
    case stage, scenes, songs, control, faders, patch, output
    var id: String { rawValue }
    /// Beginners only see the pages that aren't advanced.
    var isAdvanced: Bool { ![.stage, .scenes, .songs].contains(self) }
    var icon: String {
        switch self {
        case .stage: "theatermasks.fill"
        case .control: "slider.horizontal.3"
        case .scenes: "square.grid.2x2.fill"
        case .songs: "music.note.list"
        case .faders: "slider.vertical.3"
        case .patch: "lightbulb.fill"
        case .output: "network"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var page = DeskPage.stage
    @AppStorage("showAdvanced") private var showAdvanced = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                ForEach(DeskPage.allCases.filter { !$0.isAdvanced || showAdvanced }) { item in
                    Button { page = item } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.icon).font(.title2)
                            Text(item.rawValue.capitalized).font(.caption)
                        }
                        .frame(width: 72, height: 64)
                        .foregroundStyle(page == item ? Color.orange : Color.secondary)
                        .background(page == item ? Color.well : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    showAdvanced.toggle()
                    if !showAdvanced && page.isAdvanced { page = .stage }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: showAdvanced ? "chevron.up" : "gearshape.fill").font(.title2)
                        Text(showAdvanced ? "Less" : "More").font(.caption)
                    }
                    .frame(width: 72, height: 64)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("Version \(lightDeskVersion)").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(8)
            .background(Color.panel)

            Group {
                switch page {
                case .stage: StageView()
                case .control: ControlView(openPatch: { page = .patch })
                case .scenes: ScenesView()
                case .songs: SongsView()
                case .faders: FadersView()
                case .patch: PatchView()
                case .output: OutputView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // On top, so nothing on the page moves under his finger when it appears.
            .overlay(alignment: .top) { DarkWarning() }

            MasterStrip(openOutput: { showAdvanced = true; page = .output })
        }
        .background(Color.desk)
        .alert("Saved show", isPresented: Binding(
            get: { model.saveError != nil },
            set: { if !$0 { model.saveError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.saveError ?? "")
        }
    }
}

/// Says why the lights are dark, and fixes it. It's a view of its own because it reads the live desk.
private struct DarkWarning: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let reason = model.state.darkReason {
            HStack(spacing: 14) {
                Label(text(reason), systemImage: "exclamationmark.triangle.fill").font(.headline)
                Button(reason == .blackout ? "Turn off Blackout" : "Turn it up") { model.edit { $0.endDarkness() } }
                    .buttonStyle(.borderedProminent)
            }
            .foregroundStyle(.white)
            .padding(12)
            .background(Color.red, in: RoundedRectangle(cornerRadius: 12))
            .padding(8)
        }
    }

    private func text(_ reason: ControlState.DarkReason) -> String {
        switch reason {
        case .blackout: "Blackout is on"
        case .masterDown: "Master brightness is all the way down"
        case .masterLow: "Master brightness is very low"
        }
    }
}

/// Lines the tricks up with the music. Acts when touched, not when released,
/// because waiting for the finger to lift would make it late.
struct BeatButton: View {
    @Environment(AppModel.self) private var model
    @GestureState private var isPressed = false

    var body: some View {
        Text("Start on\nthe beat")
            .font(.callout.bold())
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 60)
            .foregroundStyle(.white)
            .background(isPressed ? Color.orange : Color.well, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($isPressed) { _, pressed, _ in pressed = true })
            .onChange(of: isPressed) { _, pressed in
                if pressed { model.startOnBeat() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Start on the beat")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.startOnBeat() }
    }
}

/// Finds the speed and the beat with the iPad's microphone.
struct ListenButton: View {
    @Environment(AppModel.self) private var model

    private var status: String {
        switch model.hearing {
        case .off: "Listen"
        case .starting: "Starting"
        case .noSound: "No sound"
        case .searching: "Listening"
        case .following: "Got it"
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Button { model.toggleListening() } label: {
                VStack(spacing: 2) {
                    Image(systemName: model.hearing == .off ? "mic" : "mic.fill").font(.title3)
                    Text(status).font(.caption)
                }
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(.white)
                .background(background, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Listen for the beat")
            .accessibilityValue(model.hearing == .off ? "Off" : status)
            if model.hearing != .off {
                HStack(spacing: 6) {
                    scaleButton("½×", 0.5, "Half speed")
                    scaleButton("2×", 2, "Double speed")
                }
            }
        }
        .alert("Microphone", isPresented: Binding(
            get: { model.microphoneProblem != nil },
            set: { if !$0 { model.microphoneProblem = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.microphoneProblem ?? "")
        }
    }

    private var background: Color {
        if model.isOnBeat { return .orange }
        return model.hearing == .off ? .well : .blue.opacity(0.5)
    }

    private func scaleButton(_ title: String, _ factor: Double, _ label: String) -> some View {
        Button { model.scaleTempo(factor) } label: {
            Text(title).font(.callout.bold())
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canScaleTempo(factor))
        .accessibilityLabel(label)
    }
}

/// Always on screen: connection, tempo, grand master and blackout.
struct MasterStrip: View {
    @Environment(AppModel.self) private var model
    let openOutput: () -> Void

    private var connection: (text: String, color: Color) {
        let enabled = model.show.outputs.filter(\.enabled)
        if enabled.isEmpty { return ("Practice", .blue) }
        if !model.status.errors.isEmpty { return ("Send error", .red) }
        if model.status.packetsPerSecond == 0 { return ("Not sending", .yellow) }
        // Art-Net has no acknowledgement, so this can't promise that the node is listening.
        return ("Sending", .green)
    }

    var body: some View {
        VStack(spacing: 12) {
            Button(action: openOutput) {
                VStack(spacing: 4) {
                    Circle().fill(connection.color).frame(width: 12, height: 12)
                    Text(connection.text).font(.caption)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { model.tapTempo() } label: {
                VStack(spacing: 2) {
                    Text("\(Int(model.bpm.rounded()))").font(.title2.bold()).monospacedDigit()
                    Text("Tap BPM").font(.caption)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            ListenButton()
            BeatButton()
            // Anything but a video keeps playing on every page, so it can be paused on every page.
            if let song = model.song, song.videoID == nil {
                Button { model.playOrPause() } label: {
                    Label("Song", systemImage: model.isSongPlaying ? "pause.fill" : "play.fill").font(.callout)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.well, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isSongPlaying ? "Pause song" : "Play song")
            }

            Text(percent(model.state.master)).font(.headline).monospacedDigit()
            VerticalFader(label: "Grand master", value: model.state.master) { value in
                model.edit { $0.master = value }
            }
            Text("Master").font(.caption).foregroundStyle(.secondary)

            Button { model.edit { $0.blackout.toggle() } } label: {
                Text("Black\nout")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 72)
                    .foregroundStyle(.white)
                    .background(model.state.blackout ? Color.red : Color.well, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Blackout")
            .accessibilityValue(model.state.blackout ? "On" : "Off")
        }
        .padding(10)
        .frame(width: 104)
        .background(Color.panel)
    }
}
