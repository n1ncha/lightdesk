import Foundation

/// Dated copies of the show, kept inside the app in case something goes missing.
public struct AutoBackups: Sendable {
    public struct Copy: Identifiable, Equatable, Sendable {
        public let url: URL
        public let date: Date
        public var id: URL { url }
    }

    /// The newest few are all kept. Further back, the last one of each day is.
    static let newest = 6
    static let days = 14

    let folder: URL
    public init(folder: URL) { self.folder = folder }

    /// Newest first.
    public func all() -> [Copy] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url -> Copy? in
            let name = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "json", name.hasPrefix("show-"), let ms = Double(name.dropFirst(5)) else { return nil }
            return Copy(url: url, date: Date(timeIntervalSince1970: ms / 1000))
        }
        .sorted { $0.date > $1.date }
    }

    /// Adds a copy, unless there's nothing in the show or it's the same as the last one.
    @discardableResult
    public func add(_ show: Show, at date: Date = Date()) -> Bool {
        guard !show.songs.isEmpty || !show.scenes.isEmpty, let data = try? show.backupData() else { return false }
        if let last = all().first, (try? Data(contentsOf: last.url)) == data { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let ms = Int((date.timeIntervalSince1970 * 1000).rounded())
            try data.write(to: folder.appendingPathComponent("show-\(ms).json"), options: .atomic)
        } catch { return false }
        prune()
        return true
    }

    private func prune() {
        var seen = Set<String>()
        for (i, copy) in all().enumerated() {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: copy.date)
            let isLastOfDay = seen.insert("\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)").inserted
            if i >= Self.newest && !(isLastOfDay && seen.count <= Self.days) { try? FileManager.default.removeItem(at: copy.url) }
        }
    }
}

/// A song that was deleted, with what it needs to come back.
public struct DeletedSong: Codable, Equatable, Identifiable, Sendable {
    public var song: Song
    /// Scenes the app made for it, which went with it.
    public var scenes: [LightScene]
    public var looks: [BlockLook]
    public var date: Date
    public var id: UUID { song.id }
}

extension Show {
    static let mostDeleted = 20

    /// Moves a song to Recently deleted. Returns music files that nothing needs any more.
    public mutating func deleteSong(_ id: UUID, at date: Date = Date()) -> [String] {
        guard let i = songs.firstIndex(where: { $0.id == id }) else { return [] }
        let song = songs.remove(at: i)
        let made = Set(song.madeSceneIDs ?? []), used = Set(song.grid?.blocks.map(\.lookID) ?? [])
        let old = DeletedSong(song: song, scenes: scenes.filter { made.contains($0.id) }, looks: looks.filter { used.contains($0.id) }, date: date)
        scenes.removeAll { made.contains($0.id) }
        deletedSongs.removeAll { $0.id == id }
        deletedSongs.insert(old, at: 0)
        var files: [String] = []
        while deletedSongs.count > Self.mostDeleted, let last = deletedSongs.last { files += forgetSong(last.id) }
        return files
    }

    /// Deletes a song for good. Returns music files that nothing needs any more.
    public mutating func forgetSong(_ id: UUID) -> [String] {
        guard let i = deletedSongs.firstIndex(where: { $0.id == id }) else { return [] }
        guard let file = deletedSongs.remove(at: i).song.audioFile,
              !(songs + deletedSongs.map(\.song)).contains(where: { $0.audioFile == file }) else { return [] }
        return [file]
    }

    public mutating func bringBackSong(_ id: UUID) {
        guard let i = deletedSongs.firstIndex(where: { $0.id == id }) else { return }
        var old = deletedSongs.remove(at: i)
        guard !songs.contains(where: { $0.id == id }) else { return }
        let gone = Set(old.song.grid?.blocks.map(\.fixtureID) ?? []).subtracting(fixtures.map(\.id))
        old.song.grid?.removeFixtures(gone)
        let knownScenes = Set(scenes.map(\.id)), knownLooks = Set(looks.map(\.id))
        scenes += old.scenes.filter { !knownScenes.contains($0.id) }
        looks += old.looks.filter { !knownLooks.contains($0.id) }
        songs.append(old.song)
    }
}
