import SwiftUI

/// Every playlist, and the one he's working on.
struct PlaylistSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var openID: UUID?
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            List {
                if let list = model.playlist(openID) { editor(list) } else { lists }
            }
            .navigationTitle(model.playlist(openID)?.name ?? "Playlists")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.playlist(openID) != nil { Button("All playlists") { openID = nil } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Delete this playlist?", isPresented: $isDeleting) {
                Button("Delete", role: .destructive) {
                    if let openID { model.deletePlaylist(openID) }
                    openID = nil
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its songs and their light shows stay in My songs.")
            }
        }
        .onAppear { if openID == nil { openID = model.run?.listID } }
    }

    @ViewBuilder private var lists: some View {
        Section {
            ForEach(model.show.playlists) { list in
                let count = model.show.entries(of: list).count
                HStack(spacing: 14) {
                    Button { openID = list.id } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "music.note.list").font(.title2).foregroundStyle(.orange).frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(list.name.isEmpty ? "No name" : list.name).font(.headline)
                                Text(count == 1 ? "1 song" : "\(count) songs").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { model.startPlaylist(list.id); dismiss() } label: { Label("Play", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                        .disabled(count == 0)
                }
            }
            Button { openID = model.addPlaylist() } label: { Label("New playlist", systemImage: "plus").frame(minHeight: 44) }
        } footer: {
            Text("A playlist plays your songs one after another, each with its own lights.")
        }
    }

    @ViewBuilder private func editor(_ list: Playlist) -> some View {
        let places = model.show.entries(of: list)
        Section {
            TextField("Playlist name", text: Binding(get: { list.name }, set: { name in model.changePlaylist(list.id) { $0.name = name } }))
                .font(.title3)
            Button { model.startPlaylist(list.id); dismiss() } label: {
                Label("Play from the start", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(places.isEmpty)
            Toggle("Play the next song by itself", isOn: Binding(get: { list.waits != true }, set: { plays in
                model.changePlaylist(list.id) { $0.waits = plays ? nil : true }
            }))
        }
        Section {
            ForEach(0..<places.count, id: \.self) { i in place(list, places.map(\.entry.id), i, places[i].song) }
            if places.isEmpty { Text("No songs yet. Add some below.").foregroundStyle(.secondary) }
        } header: {
            Text("In this playlist")
        } footer: {
            Text("Tap a song to play the list from there.")
        }
        Section {
            ForEach(model.show.songs) { song in
                Button { model.changePlaylist(list.id) { $0.entries.append(.init(songID: song.id)) } } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.orange)
                        Text(song.title.isEmpty ? "No name" : song.title)
                        Spacer()
                        if places.contains(where: { $0.song.id == song.id }) { Text("On the list").font(.footnote).foregroundStyle(.secondary) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if model.show.songs.isEmpty { Text("No songs yet. Use Add song on the Songs page first.").foregroundStyle(.secondary) }
        } header: {
            Text("Tap to add from My songs")
        }
        Section {
            Button("Delete playlist", role: .destructive) { isDeleting = true }
        }
    }

    private func place(_ list: Playlist, _ ids: [UUID], _ i: Int, _ song: Song) -> some View {
        let isNow = model.run?.entryID == ids[i]
        return HStack(spacing: 6) {
            Button { model.startPlaylist(list.id, at: ids[i]); dismiss() } label: {
                HStack(spacing: 14) {
                    Text("\(i + 1)").font(.headline).monospacedDigit().foregroundStyle(.secondary).frame(width: 34)
                    Text(song.title.isEmpty ? "No name" : song.title).font(.headline)
                    Spacer()
                    if isNow { Text("Now").font(.footnote).foregroundStyle(.orange) }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { swap(list, ids, i, i - 1) } label: { Image(systemName: "arrow.up").frame(width: 44, height: 44) }
                .disabled(i == 0).accessibilityLabel("Move \(song.title) up")
            Button { swap(list, ids, i, i + 1) } label: { Image(systemName: "arrow.down").frame(width: 44, height: 44) }
                .disabled(i == ids.count - 1).accessibilityLabel("Move \(song.title) down")
            Button { model.changePlaylist(list.id) { $0.entries.removeAll { $0.id == ids[i] } } } label: {
                Image(systemName: "minus.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Take \(song.title) off the list")
        }
        .buttonStyle(.borderless)
    }

    private func swap(_ list: Playlist, _ ids: [UUID], _ a: Int, _ b: Int) {
        guard ids.indices.contains(a), ids.indices.contains(b) else { return }
        var new = ids
        new.swapAt(a, b)
        model.changePlaylist(list.id) { $0.reorder(new) }
    }
}

/// Shows which playlist is playing and what comes next.
struct PlaylistBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let run = model.run, let list = model.playlist(run.listID) {
            let next = model.entryInPlaylist(by: 1)?.song
            HStack(spacing: 12) {
                Image(systemName: "music.note.list").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(list.name): song \(run.index + 1) of \(model.show.entries(of: list).count)").font(.headline).lineLimit(1)
                    Text(status(run.step) + (next.map { "Next: \($0.title)" } ?? "This is the last song")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { model.previousInPlaylist() } label: { Image(systemName: "backward.end.fill") }
                    .disabled(model.entryInPlaylist(by: -1) == nil).accessibilityLabel("Song before")
                Button { model.nextInPlaylist() } label: { Image(systemName: "forward.end.fill") }
                    .disabled(next == nil).accessibilityLabel("Next song")
                Button("End playlist") { model.stopPlaylist() }
            }
            .buttonStyle(.bordered)
            .padding(12)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
        }
        if let message = model.playlistMessage {
            HStack {
                Text(message).font(.callout)
                Spacer()
                Button("OK") { model.playlistMessage = nil }.buttonStyle(.bordered)
            }
        }
    }

    private func status(_ step: PlaylistRun.Step) -> String {
        switch step {
        case .starting: "Getting ready. "
        case .waiting: "Tap play when you're ready. "
        case .playing, .ended: ""
        }
    }
}
