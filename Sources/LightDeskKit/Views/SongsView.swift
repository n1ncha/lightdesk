import LightDeskCore
import SwiftUI

/// Plays a song and changes the lights at each section.
struct SongsView: View {
    @Environment(AppModel.self) private var model
    @State private var isAdding = false
    @State private var isDeleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let song = model.song {
                Picker("Lights follow", selection: Binding(get: { model.songPage }, set: { model.openSongPage($0) })) {
                    Text("Parts").tag(AppModel.SongPage.parts)
                    Text("Grid").tag(AppModel.SongPage.grid)
                    Text("Perform").tag(AppModel.SongPage.perform)
                }
                .pickerStyle(.segmented)
                GeometryReader { geo in
                    let isGrid = model.isGridOn
                    let isWide = geo.size.width > 760 && !isGrid
                    // The video has to stay the same view in both layouts, or it would stop playing.
                    let inner = isGrid ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
                    layout {
                        inner {
                            if song.videoID != nil {
                                VideoView(player: model.player)
                                    .aspectRatio(16 / 9, contentMode: .fit)
                                    .frame(width: isGrid ? 356 : nil)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            } else {
                                FileCard(song: song)
                            }
                            VStack(alignment: .leading, spacing: 12) {
                                if model.songPage == .perform { PerformControls(song: song) } else { SongControls(song: song) }
                            }
                        }
                        .frame(width: isWide ? geo.size.width * 0.5 : geo.size.width)
                        switch model.songPage {
                        case .parts: SectionList(song: song)
                        case .grid: GridPanel(song: song).id(song.id)
                        case .perform: PadsPanel(song: song).id(song.id)
                        }
                    }
                }
            } else {
                ContentUnavailableView("No song open", systemImage: "music.note.list",
                                       description: Text("Tap Add song and choose a YouTube video, a music file or a song from Apple Music. Then split the song into parts and choose what the lights do in each one."))
            }
        }
        .padding(20)
        .onAppear { if model.songID == nil { model.openSong(model.show.songs.last?.id) } }
        .onDisappear { model.stopPerforming(); model.leaveSongs() }
        .sheet(isPresented: $isAdding) { AddSongSheet() }
        .sheet(isPresented: Binding(get: { model.isSyncShown }, set: { model.isSyncShown = $0 }), onDismiss: {
            model.stopMeasuring()
            model.stopSyncTest()
        }) { SyncSheet() }
        .overlay { if model.isAddingFile { ProgressView() } }
        .alert("Add song", isPresented: Binding(
            get: { model.addSongProblem != nil }, set: { if !$0 { model.addSongProblem = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.addSongProblem ?? "")
        }
        .alert("Delete this song?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) { model.deleteSong() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its parts are deleted too. Your own scenes stay, and so does the original music file.")
        }
    }

    private var header: some View {
        HStack {
            Text("Songs").font(.largeTitle.bold())
            Spacer()
            if !model.show.songs.isEmpty {
                Menu {
                    ForEach(model.show.songs) { song in
                        Button(song.title) { model.openSong(song.id) }
                    }
                } label: {
                    Label(model.song?.title ?? "Choose a song", systemImage: "music.note").lineLimit(1)
                }
            }
            Button { isAdding = true } label: { Label("Add song", systemImage: "plus") }
            if model.song != nil {
                Button(role: .destructive) { isDeleting = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Delete song")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

/// Stands in for the video when the song is a music file or from Apple Music.
private struct FileCard: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false
    let song: Song

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                TextField("Song name", text: Binding(
                    get: { song.title }, set: { title in model.changeSong { $0.title = title } }
                ))
                .font(.headline)
                if model.isFileMissing {
                    Text("The music file isn't on this iPad. Choose it again to get the song back.").font(.callout)
                    Button("Choose file") { isChoosing = true }.buttonStyle(.borderedProminent)
                } else if song.libraryItem != nil {
                    Text("Apple Music").font(.callout).foregroundStyle(.secondary)
                } else if model.measuringID == song.id {
                    HStack { ProgressView(); Text("Finding the beat") }.font(.callout)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.audio]) { result in
            if let url = try? result.get() { model.addFile(url, to: song.id) }
        }
    }
}

private struct AddSongSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var isChoosing = false
    @State private var isPicking = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Music file") {
                    Button { isChoosing = true } label: { Label("Choose from Files", systemImage: "folder") }
                    Text("MP3, M4A and WAV files work. Subscription downloads don't.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Apple Music") {
                    Button {
                        Task { if await model.canUseLibrary() { isPicking = true } else { dismiss() } }
                    } label: { Label("Choose from your library", systemImage: "music.note.list") }
                    Text("To find a song here, first add it to your library in the Music app.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("YouTube") {
                TextField("YouTube link", text: $link)
                PasteButton(payloadType: String.self) { items in link = items.first ?? "" }
                Text("In YouTube, tap Share, then Copy link.").font(.footnote).foregroundStyle(.secondary)
                if !link.isEmpty && Song.videoID(from: link) == nil {
                    Text("That isn't a link to a YouTube video.").foregroundStyle(.red)
                }
                }
            }
            .navigationTitle("Add song")
            .sheet(isPresented: $isPicking) {
                LibraryPicker { item in
                    isPicking = false
                    guard let item else { return }
                    model.addLibrarySong(title: item.title ?? "Apple Music song",
                                         item: LibraryItem(id: String(item.persistentID), storeID: item.playbackStoreID),
                                         bpm: Double(item.beatsPerMinute))
                    dismiss()
                }
                .ignoresSafeArea()
            }
            .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.audio]) { result in
                if let url = try? result.get() { model.addFile(url); dismiss() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        if let id = Song.videoID(from: link) { model.addSong(videoID: id) }
                        dismiss()
                    }
                    .disabled(Song.videoID(from: link) == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct SongControls: View {
    @Environment(AppModel.self) private var model
    let song: Song

    var body: some View {
        if let problem = model.songProblem {
            HStack {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Spacer()
                Button("Try again") { model.retrySong() }.buttonStyle(.bordered)
            }
            .font(.callout)
        }
        HStack(spacing: 10) {
            Button { model.playOrPause() } label: {
                Image(systemName: model.isSongPlaying ? "pause.fill" : "play.fill").font(.title2)
                    .frame(width: 60, height: 44)
            }
            .accessibilityLabel(model.isSongPlaying ? "Pause" : "Play")
            if !model.isGridOn {
                Button { model.addSection() } label: {
                    Label("New part here", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .buttonStyle(.borderedProminent)
        ShowMakerPanel(song: song)
        HStack {
            Text(tempo).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            if song.bpm != nil {
                Button("½×") { model.scaleSong(0.5) }.disabled(!song.canScale(0.5)).accessibilityLabel("Half speed")
                Button("2×") { model.scaleSong(2) }.disabled(!song.canScale(2)).accessibilityLabel("Double speed")
            }
        }
        .buttonStyle(.bordered)
        HStack {
            Button { model.isSyncShown = true } label: { Label("Sync speaker", systemImage: "hifispeaker.fill") }
                .buttonStyle(.bordered)
                .disabled(model.showStep != .idle)
            if model.needsSync {
                Label("\(model.speaker.name) isn't synced yet", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.yellow)
            } else if model.showError != nil {
                Label("This show needs moving into time", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.yellow)
            } else {
                Text("\(model.speaker.name), \(model.speakerDelay, specifier: "%.2f") s late").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var tempo: String {
        if model.measuringID == song.id { return "Finding this song's speed. You can make parts while you wait." }
        if let bpm = song.bpm, song.beatOne != nil {
            return "Tricks follow this song at \(Int(bpm.rounded())) BPM. To move the \"1\", touch Start on the beat while it plays."
        }
        if song.bpm != nil { return "Apple Music gave this song's speed. Touch Start on the beat on a \"1\" while it plays." }
        return "To make tricks follow the beat, play the song and use Listen or Tap BPM. Then touch Start on the beat on a \"1\"."
    }
}

/// Offers lights for the whole song.
private struct ShowMakerPanel: View {
    @Environment(AppModel.self) private var model
    @State private var isAsking = false
    /// Whether to hear the song again, rather than only try new colors.
    @State private var isFresh = false
    let song: Song

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.showStep {
            case .idle:
                HStack {
                    Button { ask(fresh: false) } label: {
                        Label(song.analysis == nil ? "Make a light show" : "Try another idea", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    if song.analysis != nil {
                        Button("Hear it again") { ask(fresh: true) }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!model.canMakeShow)
                if let message = model.showMessage {
                    Text(message).font(.callout)
                } else if song.analysis == nil && song.audioFile == nil {
                    Text("The song plays once, out loud, while the iPad listens.").font(.footnote).foregroundStyle(.secondary)
                }
            case .starting, .waiting:
                progress("Starting the song")
            case .listening:
                progress("Listening. Let the song play to the end, and keep the room quiet.")
            case .thinking:
                HStack { ProgressView(); Text("Making your show") }.font(.callout)
            }
        }
        .alert("Replace this song's lights?", isPresented: $isAsking) {
            Button("Replace", role: .destructive) { model.makeShow(fresh: isFresh) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The new show takes the place of this song's blocks and parts, and of any scenes the app made for it. Your own scenes stay.")
        }
    }

    private func ask(fresh: Bool) {
        isFresh = fresh
        if song.sections.count > 1 || song.grid?.blocks.isEmpty == false { isAsking = true } else { model.makeShow(fresh: fresh) }
    }

    private func progress(_ text: String) -> some View {
        HStack {
            ProgressView()
            Text(text).font(.callout)
            Spacer()
            Button("Stop") { model.stopMakingShow() }.buttonStyle(.bordered)
        }
    }
}

private struct SectionList: View {
    @Environment(AppModel.self) private var model
    let song: Song

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Timeline(song: song)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(song.sections) { section in
                        SectionRow(section: section, isCurrent: section.id == model.currentSectionID)
                    }
                }
            }
        }
    }
}

func clockText(_ seconds: Double) -> String {
    let tenths = Int((max(0, seconds) * 10).rounded(.down))
    let rest = tenths % 600
    return "\(tenths / 600):\(rest < 100 ? "0" : "")\(rest / 10).\(rest % 10)"
}

private func sectionColor(_ index: Int) -> Color {
    Color(hue: (Double(index) * 0.15 + 0.55).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.75)
}

/// The whole song. Drag anywhere on it to move through the song.
struct Timeline: View {
    @Environment(AppModel.self) private var model
    let song: Song
    /// Where the finger is while dragging, in seconds.
    @State private var target: Double?

    var body: some View {
        let length = max(1, model.songDuration > 0 ? model.songDuration : (song.sections.last?.start ?? 0) + 5)
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let scale = geo.size.width / length
                ZStack(alignment: .leading) {
                    Color.well
                    if !model.isGridOn {
                        ForEach(Array(song.sections.enumerated()), id: \.element.id) { index, section in
                            sectionColor(index)
                                .frame(width: max(2, (end(index, length) - section.start) * scale - 2))
                                .offset(x: section.start * scale)
                        }
                    }
                    if model.isPerforming, let loop = model.loop {
                        Color.orange.opacity(0.6).frame(width: max(4, (min(length, loop.to) - loop.from) * scale)).offset(x: loop.from * scale)
                    }
                    Color.white.frame(width: target == nil ? 3 : 6).offset(x: min(length, target ?? model.songTime) * scale)
                }
                .contentShape(Rectangle())
                .allowsHitTesting(!model.isRecording)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in target = place(drag.location.x, geo.size.width, length) }
                    .onEnded { drag in
                        target = nil
                        model.seek(to: place(drag.location.x, geo.size.width, length))
                    })
            }
            .frame(height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Place in the song")
            .accessibilityValue(clockText(model.songTime))
            .accessibilityAdjustableAction { direction in
                model.seek(to: model.songTime + (direction == .increment ? 5 : -5))
            }
            Text("\(clockText(target ?? model.songTime)) of \(clockText(model.songDuration))").font(.callout).monospacedDigit()
        }
    }

    private func place(_ x: CGFloat, _ width: CGFloat, _ length: Double) -> Double {
        Double(min(1, max(0, x / max(1, width)))) * length
    }

    private func end(_ index: Int, _ length: Double) -> Double {
        index + 1 < song.sections.count ? song.sections[index + 1].start : length
    }
}

private struct SectionRow: View {
    @Environment(AppModel.self) private var model
    let section: SongSection
    let isCurrent: Bool

    private static let tricks: [(kind: EffectKind, name: String)] = [
        (.pulse, "Breathe"), (.chase, "Chase"), (.rainbow, "Rainbow"), (.circle, "Circles"),
    ]

    private var sceneName: String {
        guard let id = section.sceneID else { return "No scene" }
        return model.show.scenes.first { $0.id == id }?.name ?? "Scene was deleted"
    }

    private var trickName: String {
        guard let trick = section.trick else { return "No trick" }
        return Self.tricks.first { $0.kind == trick }?.name ?? trick.label
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { model.jump(to: section) } label: {
                    Label(clockText(section.start), systemImage: "play.circle").monospacedDigit()
                }
                TextField("Name", text: Binding(
                    get: { section.name }, set: { name in model.changeSection(section.id) { $0.name = name } }
                ))
                nudge("minus", -0.1, "Start earlier")
                nudge("plus", 0.1, "Start later")
                Button(role: .destructive) { model.changeSong { $0.removeSection(section.id) } } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Delete part")
            }
            HStack {
                sceneMenu
                trickMenu
            }
            if model.canFollowTune {
                Toggle("Kinta follows the tune", isOn: Binding(
                    get: { section.followsTune == true },
                    set: { isOn in model.changeSection(section.id) { $0.followsTune = isOn ? true : nil } }
                ))
                .font(.callout)
            }
        }
        .buttonStyle(.bordered)
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isCurrent ? Color.orange : Color.clear, lineWidth: 3))
    }

    private var sceneMenu: some View {
        Menu {
            Button("No scene") { model.changeSection(section.id) { $0.sceneID = nil } }
            ForEach(model.show.scenes) { scene in
                Button(scene.name) { model.changeSection(section.id) { $0.sceneID = scene.id } }
            }
            Button { model.saveSceneForSection(section) } label: {
                Label("Save the lights now as a new scene", systemImage: "star.fill")
            }
        } label: {
            Label(sceneName, systemImage: "square.grid.2x2.fill").lineLimit(1).frame(maxWidth: .infinity, minHeight: 32)
        }
    }

    private var trickMenu: some View {
        Menu {
            Button("No trick") { model.changeSection(section.id) { $0.trick = nil } }
            ForEach(Self.tricks.filter { able($0.kind) }, id: \.name) { trick in
                Button(trick.name) { model.changeSection(section.id) { $0.trick = trick.kind } }
            }
        } label: {
            Label(trickName, systemImage: "wand.and.stars").lineLimit(1).frame(maxWidth: .infinity, minHeight: 32)
        }
    }

    private func able(_ kind: EffectKind) -> Bool { model.show.fixtures.contains { kind.works(with: $0.profile) } }

    private func nudge(_ icon: String, _ amount: Double, _ label: String) -> some View {
        Button { model.changeSection(section.id) { $0.start += amount } } label: { Image(systemName: icon) }
            .accessibilityLabel(label)
    }
}
