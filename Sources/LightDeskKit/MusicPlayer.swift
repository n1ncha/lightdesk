import AVFoundation
import Foundation
import LightDeskCore

/// What the Songs page needs from anything that plays a song.
@MainActor
protocol SongPlayer: AnyObject {
    func play()
    func pause()
    func seek(to time: Double)
}

extension VideoPlayer: SongPlayer {}

/// A player that has to be asked where it is, and that plays without being on screen.
@MainActor
protocol PolledPlayer: SongPlayer {
    var isPlaying: Bool { get }
    var time: Double { get }
    var duration: Double { get }
    func poll()
}

/// Plays music files, which are copied into the app's own folder.
@MainActor
final class MusicPlayer: PolledPlayer {
    private var audio: AVAudioPlayer?
    /// While the microphone is on it has already set the iPad's sound up for both.
    var isMicrophoneOn = false

    var isPlaying: Bool { audio?.isPlaying ?? false }
    var time: Double { audio?.currentTime ?? 0 }
    var duration: Double { audio?.duration ?? 0 }

    func load(_ url: URL) throws {
        audio = nil
        let player = try AVAudioPlayer(contentsOf: url)
        player.prepareToPlay()
        audio = player
    }

    func unload() {
        audio?.stop()
        audio = nil
    }

    func play() {
        if !isMicrophoneOn {
            // Playback is heard even when the iPad is set to silent.
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        audio?.play()
    }

    func pause() { audio?.pause() }
    func poll() {}
    func seek(to time: Double) { audio?.currentTime = min(max(0, time), max(0, duration - 0.05)) }
}

enum MusicFiles {
    private static var folder: URL { URL.documentsDirectory.appending(path: "Songs") }

    static func url(_ name: String) -> URL { folder.appending(path: name) }
    static func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }
    static func delete(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    /// Copies a chosen file into the app and returns its new name.
    static func bringIn(_ source: URL) throws -> String {
        let hasAccess = source.startAccessingSecurityScopedResource()
        defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ending = source.pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let name = UUID().uuidString + "." + (ending.isEmpty ? "audio" : String(ending.prefix(8)))
        try FileManager.default.copyItem(at: source, to: url(name))
        do {
            // Copy-protected and damaged files fail here.
            _ = try AVAudioPlayer(contentsOf: url(name))
        } catch {
            delete(name)
            throw error
        }
        return name
    }

    /// Reads the whole song to find its speed. This takes a few seconds.
    static func measure(_ name: String) -> (bpm: Double, firstBeat: Double)? {
        var meter: BeatMeter?
        read(name) { sound, rate in
            if meter == nil { meter = BeatMeter(sampleRate: rate) }
            meter?.process(sound)
        }
        return meter?.result()
    }

    /// Reads the whole song to make a show from.
    static func record(_ name: String) -> SongRecorder? {
        var recorder: SongRecorder?
        read(name) { sound, rate in
            if recorder == nil { recorder = SongRecorder(sampleRate: rate) }
            recorder?.add(sound)
        }
        return recorder
    }

    private static func read(_ name: String, _ use: ([Float], Double) -> Void) {
        guard let file = try? AVAudioFile(forReading: url(name)) else { return }
        let format = file.processingFormat
        guard format.sampleRate > 0, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) else { return }
        while file.framePosition < file.length {
            do { try file.read(into: buffer) } catch { break }
            let count = Int(buffer.frameLength)
            guard count > 0, let channels = buffer.floatChannelData else { break }
            var mono = Array(UnsafeBufferPointer(start: channels[0], count: count))
            if format.channelCount > 1 {
                for i in 0..<count { mono[i] = (mono[i] + channels[1][i]) * 0.5 }
            }
            use(mono, format.sampleRate)
        }
    }
}
