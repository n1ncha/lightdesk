import AVFoundation
import Foundation
import LightDeskCore

/// Listens to the room and follows the beat. Sound is measured as it arrives and never saved or sent.
///
/// Sound arrives on a background thread, so `lock` guards everything below it.
final class Microphone: @unchecked Sendable {
    enum Problem: LocalizedError {
        case notInProject, notAllowed, noInput

        var errorDescription: String? {
            switch self {
            case .notInProject: "In Swift Playground, open App Settings > Capabilities, add Microphone, then run LightDesk again."
            case .notAllowed: "Turn on LightDesk in the iPad's Settings > Privacy & Security > Microphone."
            case .noInput: "The iPad isn't offering a microphone right now. Close other apps that may be using it, then try again."
            }
        }
    }

    struct Report {
        var beat: BeatFollower.Beat?
        var isFollowing = false
        var level = 0.0
        /// When sound last arrived, on the `ProcessInfo.systemUptime` clock.
        var lastSound = 0.0
    }

    /// Only used from the main thread.
    private var audio: AVAudioEngine?

    private let lock = NSLock()
    private var detector: BeatDetector?
    private var follower = BeatFollower()
    private var preferredBPM: Double?
    private var report = Report()
    /// Sound kept while making a show, only in memory, and when it began.
    private var recorder: SongRecorder?
    private var recordingStart: Double?
    private var rate = 0.0

    static func askPermission() async throws {
        // iPadOS closes an app that asks for the microphone without this entry.
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else { throw Problem.notInProject }
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.notAllowed }
    }

    @MainActor func start() throws {
        tearDown()
        let session = AVAudioSession.sharedInstance()
        // Mixing lets music from another app on this iPad keep playing.
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem.noInput }

        lock.lock()
        detector = BeatDetector(sampleRate: format.sampleRate)
        detector?.preferredBPM = preferredBPM
        follower.reset()
        report = Report()
        // A restart leaves a hole in the sound.
        recorder = nil
        self.rate = format.sampleRate
        lock.unlock()

        let rate = format.sampleRate
        let hear: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { [weak self] buffer, when in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            let end = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: when.hostTime) + Double(samples.count) / rate
                : ProcessInfo.processInfo.systemUptime
            self?.process(samples, end: end)
        }
        input.installTap(onBus: 0, bufferSize: 4800, format: format, block: hear)
        audio = engine
        engine.prepare()
        do { try engine.start() } catch { tearDown(); throw error }
    }

    /// Turning the iPad's sound off would also stop a song this app is playing.
    @MainActor func stop(keepSound: Bool) {
        tearDown()
        if !keepSound { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    @MainActor private func tearDown() {
        audio?.inputNode.removeTap(onBus: 0)
        audio?.stop()
        audio = nil
    }

    private func process(_ samples: [Float], end: Double) {
        lock.lock(); defer { lock.unlock() }
        if recorder != nil {
            if recordingStart == nil { recordingStart = end - Double(samples.count) / rate }
            recorder?.add(samples)
        }
        guard let estimate = detector?.process(samples) else {
            report.level = detector?.level ?? 0
            report.lastSound = ProcessInfo.processInfo.systemUptime
            return
        }
        if let beat = follower.update(estimate, at: end) { report.beat = beat }
        report.isFollowing = follower.isFollowing
        report.level = detector?.level ?? 0
        report.lastSound = ProcessInfo.processInfo.systemUptime
    }

    func startRecording() {
        lock.lock(); defer { lock.unlock() }
        guard rate > 0 else { return }
        recorder = SongRecorder(sampleRate: rate)
        recordingStart = nil
    }

    /// Hands over the sound and forgets it. Nil if the microphone was interrupted.
    func finishRecording() -> (recorder: SongRecorder, start: Double)? {
        lock.lock(); defer { lock.unlock() }
        defer { recorder = nil; recordingStart = nil }
        guard let recorder, let recordingStart else { return nil }
        return (recorder, recordingStart)
    }

    /// Settles whether to follow the slow or fast version of a beat. Nil goes back to guessing.
    func prefer(_ bpm: Double?) {
        lock.lock(); defer { lock.unlock() }
        preferredBPM = bpm
        detector?.preferredBPM = bpm
        follower.reset()
        report.beat = nil
        report.isFollowing = false
    }

    /// The latest news. Each beat is only handed over once.
    func takeReport() -> Report {
        lock.lock(); defer { lock.unlock() }
        defer { report.beat = nil }
        return report
    }
}
