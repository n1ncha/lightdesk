import Foundation
import LightDeskCore
import MediaPlayer
import SwiftUI

/// Plays songs from the Apple Music library on this iPad.
///
/// Apple keeps the sound itself private, so only the place in the song is known.
@MainActor
final class LibraryPlayer: PolledPlayer {
    enum Problem: LocalizedError {
        case notInProject, notAllowed, notFound

        var errorDescription: String? {
            switch self {
            case .notInProject: "In Swift Playground, open App Settings > Capabilities, add Media Library (it may be called Apple Music), then run LightDesk again."
            case .notAllowed: "Turn on LightDesk in the iPad's Settings > Privacy & Security > Media & Apple Music."
            case .notFound: "This song isn't in the Apple Music library on this iPad. Add it in the Music app, then try again."
            }
        }
    }

    var onProblem: (String) -> Void = { _ in }
    private var player: MPMusicPlayerController?
    private var length = 0.0
    /// A place to start from. The player forgets jumps made before it first plays.
    private var startTime: Double?

    nonisolated static func askPermission() async throws {
        // iPadOS closes an app that asks for the library without this entry.
        guard Bundle.main.object(forInfoDictionaryKey: "NSAppleMusicUsageDescription") != nil else { throw Problem.notInProject }
        let status: MPMediaLibraryAuthorizationStatus = await withCheckedContinuation { done in
            MPMediaLibrary.requestAuthorization { done.resume(returning: $0) }
        }
        guard status == .authorized else { throw Problem.notAllowed }
    }

    func load(_ item: LibraryItem) throws {
        unload()
        let player = MPMusicPlayerController.applicationMusicPlayer
        let query = MPMediaQuery.songs()
        if let id = UInt64(item.id) {
            query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: id), forProperty: MPMediaItemPropertyPersistentID))
        }
        if let found = query.items?.first, String(found.persistentID) == item.id {
            player.setQueue(with: MPMediaItemCollection(items: [found]))
            length = found.playbackDuration
        } else if let store = item.storeID {
            // Library numbers differ between iPads, but Apple Music's own number is the same everywhere.
            player.setQueue(with: [store])
        } else {
            throw Problem.notFound
        }
        player.repeatMode = .none
        player.shuffleMode = .off
        self.player = player
        let ready: @Sendable (Error?) -> Void = { [weak self] error in
            guard let text = error?.localizedDescription else { return }
            Task { @MainActor in self?.onProblem("Apple Music couldn't get this song ready. \(text)") }
        }
        player.prepareToPlay(completionHandler: ready)
    }

    func unload() {
        player?.stop()
        player = nil
        length = 0
        startTime = nil
    }

    var isPlaying: Bool { player?.playbackState == .playing }

    var time: Double {
        if let startTime { return startTime }
        let now = player?.currentPlaybackTime ?? 0
        return now.isFinite ? max(0, now) : 0
    }

    var duration: Double {
        if length == 0, let found = player?.nowPlayingItem?.playbackDuration, found.isFinite { length = found }
        return length
    }

    /// Finishes a jump that was asked for before the song first played.
    func poll() {
        guard isPlaying, let start = startTime else { return }
        startTime = nil
        player?.currentPlaybackTime = start
    }

    func play() { player?.play() }
    func pause() { player?.pause() }

    func seek(to time: Double) {
        guard let player else { return }
        if player.playbackState == .stopped { startTime = time } else { player.currentPlaybackTime = time }
    }
}

/// Apple's own screen for picking a song from the library.
struct LibraryPicker: UIViewControllerRepresentable {
    let onPick: (MPMediaItem?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = false
        picker.showsCloudItems = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: MPMediaPickerController, context: Context) {}

    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        let onPick: (MPMediaItem?) -> Void
        init(onPick: @escaping (MPMediaItem?) -> Void) { self.onPick = onPick }
        func mediaPicker(_ mediaPicker: MPMediaPickerController, didPickMediaItems collection: MPMediaItemCollection) { onPick(collection.items.first) }
        func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) { onPick(nil) }
    }
}
