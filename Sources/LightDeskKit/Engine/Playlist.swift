import Foundation

/// Songs to play in order, like a set list.
public struct Playlist: Codable, Equatable, Identifiable, Sendable {
    /// A place on the list. The same song can have several.
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var songID: UUID
        public init(songID: UUID) { self.songID = songID }
    }

    public var id = UUID()
    public var name: String
    /// Deleted songs keep their places, in case they're brought back.
    public var entries: [Entry] = []
    /// Whether to wait for a tap before each song.
    public var waits: Bool?

    public init(name: String) { self.name = name }

    /// Puts the entries that are on screen in a new order. Hidden ones go last.
    mutating func reorder(_ ids: [UUID]) {
        let shown = ids.compactMap { id in entries.first { $0.id == id } }
        entries = shown + entries.filter { !ids.contains($0.id) }
    }
}

extension Show {
    /// The places on a list whose songs are still here.
    public func entries(of list: Playlist) -> [(entry: Playlist.Entry, song: Song)] {
        list.entries.compactMap { entry in songs.first { $0.id == entry.songID }.map { (entry, $0) } }
    }
}
