import SwiftUI

/// Every song he has worked on, and the ones deleted lately.
struct SongListSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: Song?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.show.songs) { song in row(song) }
                    if model.show.songs.isEmpty { Text("No songs yet").foregroundStyle(.secondary) }
                } footer: {
                    Text("Tap a song to work on it. To change its name, open it and tap the name.")
                }
                if !model.show.deletedSongs.isEmpty {
                    Section {
                        ForEach(model.show.deletedSongs) { old in deletedRow(old) }
                    } header: {
                        Text("Recently deleted")
                    } footer: {
                        Text("The last 20 deleted songs are kept here, with their shows.")
                    }
                }
            }
            .navigationTitle("My songs")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Delete this song?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Delete", role: .destructive) {
                    if let deleting { model.deleteSong(deleting.id) }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text("\(deleting?.title ?? "It") moves to Recently deleted, where you can bring it back.")
            }
        }
    }

    private func row(_ song: Song) -> some View {
        HStack(spacing: 14) {
            Button { model.openSong(song.id); dismiss() } label: {
                HStack(spacing: 14) {
                    Image(systemName: icon(song)).font(.title2).foregroundStyle(.orange).frame(width: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title.isEmpty ? "No name" : song.title).font(.headline)
                        Text(details(song)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if song.id == model.songID { Text("Open now").font(.footnote).foregroundStyle(.orange) }
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { deleting = song } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete \(song.title)")
        }
    }

    private func deletedRow(_ old: DeletedSong) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon(old.song)).font(.title2).foregroundStyle(.secondary).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(old.song.title.isEmpty ? "No name" : old.song.title).font(.headline)
                Text("Deleted \(old.date.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Bring back") { model.bringBackSong(old.id) }.buttonStyle(.bordered)
        }
    }

    private func icon(_ song: Song) -> String {
        if song.videoID != nil { return "play.rectangle.fill" }
        return song.audioFile != nil ? "waveform" : "music.note"
    }

    private func details(_ song: Song) -> String {
        let kind = song.videoID != nil ? "YouTube" : song.audioFile != nil ? "Music file" : "Apple Music"
        let blocks = song.grid?.blocks.count ?? 0
        if song.grid?.isOn == true && blocks > 0 { return "\(kind), \(blocks) blocks on the grid" }
        let parts = song.sections.count
        return parts > 1 ? "\(kind), \(parts) parts" : kind
    }
}

/// Copies the app made by itself.
struct AutoBackupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var copies: [AutoBackups.Copy] = []
    @State private var chosen: Show?
    @State private var isBroken = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(copies) { copy in
                        Button(copy.date.formatted(date: .abbreviated, time: .shortened)) { open(copy) }
                    }
                    if copies.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                } footer: {
                    Text("The app makes these while you work. They're deleted along with the app, so use Save backup too.")
                }
                if isBroken { Text("That copy couldn't be opened. Nothing was changed.").foregroundStyle(.red) }
            }
            .navigationTitle("Automatic backups")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { copies = AppModel.autoBackups.all() }
            .alert("Go back to this copy?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } })) {
                Button("Go back", role: .destructive) {
                    if let chosen { model.restore(chosen) }
                    chosen = nil
                    dismiss()
                }
                Button("Cancel", role: .cancel) { chosen = nil }
            } message: {
                Text(summary)
            }
        }
    }

    private var summary: String {
        guard let chosen else { return "" }
        let names = chosen.songs.map(\.title).joined(separator: ", ")
        return "It has \(chosen.scenes.count) scenes and \(chosen.songs.count) songs\(names.isEmpty ? "" : ": " + names). It replaces what's in the app now, which is added to this list first."
    }

    private func open(_ copy: AutoBackups.Copy) {
        chosen = try? Show(backup: Data(contentsOf: copy.url))
        isBroken = chosen == nil
    }
}
