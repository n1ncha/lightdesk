import Foundation

/// The drawing as it's safe to play. More than three flashes a second can cause seizures, so blocks that would
/// flash faster are held, shortened or skipped. The drawing itself isn't changed.
struct FlashGuard {
    private let tracks: [UUID: [LightBlock]]

    /// From one time that a light (or the whole room) comes on to the next.
    static let flash = ShowMaker.shortestChange
    /// From one color to another without going dark. There and back is one flash.
    static let color = ShowMaker.shortestChange / 2

    private struct Track { var blocks: [LightBlock] = [], cameOn = -Double.infinity, changed = -Double.infinity }

    /// `isDark` says which blocks don't make light, because their look keeps that light off.
    init(_ grid: SongGrid, isDark: (LightBlock) -> Bool = { _ in false }) {
        var tracks: [UUID: Track] = [:], roomCameOn = -Double.infinity, roomEnd = -Double.infinity, roomLast: UUID?
        // The next block is last.
        var queue = grid.blocks.filter { !isDark($0) }.sorted { ($0.start, $0.end) > ($1.start, $1.end) }
        let same = 0.01, slack = 0.01
        while var block = queue.popLast() {
            var track = tracks[block.fixtureID, default: Track()]
            if let last = track.blocks.last, block.start - last.end < same {
                let i = track.blocks.count - 1
                // A gap this small is only a flicker.
                track.blocks[i].end = max(last.end, block.start)
                let isLong = block.start - track.changed >= Self.color - slack
                if last.lookID != block.lookID && !isLong {
                    // Too soon for another color, so the one that's on stays longer.
                    let next = track.changed + Self.color
                    if block.end - next > SongGrid.shortest {
                        track.blocks[i].end = next
                        block.start = next
                        track.blocks.append(block)
                        track.changed = next
                    } else {
                        track.blocks[i].end = max(last.end, block.end)
                    }
                } else if last.lookID == block.lookID {
                    track.blocks[i].end = max(last.end, block.end)
                } else {
                    track.blocks.append(block)
                    track.changed = block.start
                }
            } else {
                let isRoomDark = block.start - roomEnd >= same
                let next = max(track.cameOn, isRoomDark ? roomCameOn : -Double.infinity) + Self.flash
                if next - block.start > slack {
                    // Its light may still come on a little late, if enough of it is left.
                    guard block.end - next > SongGrid.shortest else { continue }
                    block.start = next
                    queue.insert(block, at: queue.firstIndex { $0.start <= next } ?? queue.count)
                    continue
                }
                if isRoomDark {
                    roomCameOn = block.start
                } else if block.start > roomEnd, let id = roomLast, id != block.fixtureID, let i = tracks[id]?.blocks.indices.last {
                    tracks[id]?.blocks[i].end = block.start
                }
                track.cameOn = block.start
                track.changed = block.start
                track.blocks.append(block)
            }
            if let end = track.blocks.last?.end, end > roomEnd {
                roomEnd = end
                roomLast = block.fixtureID
            }
            tracks[block.fixtureID] = track
        }
        self.tracks = tracks.mapValues(\.blocks)
    }

    /// The look of each light that's on.
    func looks(at time: Double) -> [UUID: UUID] {
        tracks.compactMapValues { blocks in
            // The last block that has begun.
            var low = 0, high = blocks.count
            while low < high {
                let middle = (low + high) / 2
                if blocks[middle].start <= time { low = middle + 1 } else { high = middle }
            }
            return low > 0 && time < blocks[low - 1].end ? blocks[low - 1].lookID : nil
        }
    }
}
