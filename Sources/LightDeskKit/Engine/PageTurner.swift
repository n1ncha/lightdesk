import Foundation

/// Turns the grid's pages while the song plays. After he turns one himself, it waits for the song's next page.
struct PageTurner: Equatable {
    private var left: Page?

    private struct Page: Equatable { var first, bars: Int }

    /// Pages always start in the same places.
    private func page(_ songBar: Int, _ bars: Int, from firstBar: Int) -> Page {
        Page(first: firstBar + max(0, Int((Double(songBar - firstBar) / Double(bars)).rounded(.down))) * bars, bars: bars)
    }

    /// He turned the page while the song was at this bar.
    mutating func turnedByHand(songBar: Int, bars: Int, from firstBar: Int) { left = page(songBar, bars, from: firstBar) }

    mutating func start() { left = nil }

    /// The bar to show, or nil to stay. `soon` is the bar the playing song is about to be in.
    mutating func next(songBar: Int, soon: Int? = nil, shown: Int, bars: Int, from firstBar: Int) -> Int? {
        if songBar >= shown && songBar < shown + bars { left = nil; return nil }
        // A player that hiccups can fall back a little. Turning back for that would only flicker.
        if songBar < shown, let soon, soon >= shown { return nil }
        let now = page(songBar, bars, from: firstBar)
        if let left {
            // Zooming isn't the song moving on.
            if left.bars != bars { self.left = now; return nil }
            if left == now { return nil }
        }
        left = nil
        return now.first
    }
}
