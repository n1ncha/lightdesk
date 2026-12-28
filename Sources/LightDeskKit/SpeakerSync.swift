import AVFoundation
import Foundation
import LightDeskCore

/// Where the iPad's sound is going.
struct Speaker: Equatable {
    var id: String
    var name: String
    var isWireless: Bool

    static let unknown = Speaker(id: "speaker", name: "iPad speaker", isWireless: false)

    static var current: Speaker {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return .unknown }
        let wireless: [AVAudioSession.Port] = [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .airPlay, .carAudio]
        // Every iPad speaker is the same speaker here.
        if port.portType == .builtInSpeaker { return .unknown }
        return Speaker(id: port.uid, name: port.portName, isWireless: wireless.contains(port.portType))
    }
}

/// Plays the clicks.
@MainActor
final class SyncPlayer {
    private var audio: AVAudioPlayer?
    var isPlaying: Bool { audio?.isPlaying ?? false }
    var time: Double { audio?.currentTime ?? 0 }

    func play(_ wave: Data, repeats: Bool, isMicrophoneOn: Bool) throws {
        if !isMicrophoneOn {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        }
        let player = try AVAudioPlayer(data: wave)
        player.numberOfLoops = repeats ? -1 : 0
        player.prepareToPlay()
        player.play()
        audio = player
    }

    func stop() {
        audio?.stop()
        audio = nil
    }
}

/// Finds out how late the speaker plays, so the lights can wait for it.
extension AppModel {
    enum SyncStep: Equatable { case idle, starting, listening, thinking }

    private static let delaysKey = "speakerDelays"
    private var delays: [String: Double] { UserDefaults.standard.dictionary(forKey: Self.delaysKey) as? [String: Double] ?? [:] }

    /// Uses the right delay whenever the sound moves to another speaker.
    func watchSpeaker() {
        useSpeaker(.current)
        _ = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.useSpeaker(.current) }
        }
    }

    private func useSpeaker(_ new: Speaker) {
        guard new != speaker || currentDelay != delays[new.id] ?? 0 else { return }
        speaker = new
        currentDelay = delays[new.id] ?? 0
    }

    func saveDelay() {
        var all = delays
        all[speaker.id] = currentDelay
        UserDefaults.standard.set(all, forKey: Self.delaysKey)
    }

    /// True for a wireless speaker that has never been synced.
    var needsSync: Bool { _ = currentDelay; return speaker.isWireless && delays[speaker.id] == nil }

    /// Opens the sync screen once for each new wireless speaker.
    func offerSync() -> Bool {
        guard needsSync, wasSyncOffered.insert(speaker.id).inserted else { return false }
        showMessage = "Sync your speaker first, then make the light show."
        isSyncShown = true
        return true
    }

    // MARK: Measuring

    func measureDelay() {
        guard syncStep == .idle, showStep == .idle else { return }
        stopRecording()
        stopSyncTest()
        syncMessage = nil
        songPlayer.pause()
        wasListening = hearing != .off
        if !wasListening { toggleListening() }
        syncStarts = []
        syncStarted = 0
        syncStep = .starting
    }

    /// Runs with every screen refresh.
    func followSync() {
        guard syncStep == .starting || syncStep == .listening else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if hearing == .off {
            endSync(microphoneProblem ?? "The microphone was turned off. Try again.")
            microphoneProblem = nil
            return
        }
        guard hearing != .starting else { return }
        if syncStep == .starting {
            if syncStarted == 0 { syncStarted = now }
            // Turning the microphone on can interrupt the speaker for a moment.
            guard now - syncStarted > 1 else { return }
            microphone.startRecording()
            do {
                try syncPlayer.play(SyncSound.measuringWave(), repeats: false, isMicrophoneOn: true)
                syncStarted = now
                syncStep = .listening
            } catch {
                endSync("The clicks couldn't be played. Try again.")
            }
            return
        }
        if syncPlayer.isPlaying, syncPlayer.time > 0.3 { syncStarts.append(now - syncPlayer.time) }
        guard now - syncStarted > SyncSound.length + SyncSound.longestDelay + 0.3 else { return }
        let starts = syncStarts.sorted(), speakerID = speaker.id
        guard let heard = microphone.finishRecording(), !starts.isEmpty else {
            endSync("The sound was interrupted. Try again.")
            return
        }
        let begin = starts[starts.count / 2] - heard.start
        endSync(nil)
        syncStep = .thinking
        Task {
            let found = await Task.detached(priority: .userInitiated) { SyncSound.delay(in: heard.recorder, soundStart: begin) }.value
            syncStep = .idle
            guard speaker.id == speakerID else {
                syncMessage = "The sound moved to another speaker. Try again."
                return
            }
            guard let found else {
                syncMessage = "The clicks weren't clear enough. Turn the speaker up, move the iPad closer and try again. You can also set the delay by eye below."
                return
            }
            speakerDelay = (found * 100).rounded() / 100
            syncMessage = "Done. This speaker plays \(String(format: "%.2f", speakerDelay)) seconds late, and the lights now wait for it."
        }
    }

    func stopMeasuring() {
        if syncStep == .starting || syncStep == .listening { endSync("Stopped. Nothing was changed.") }
    }

    private func endSync(_ message: String?) {
        _ = microphone.finishRecording()
        syncPlayer.stop()
        if !wasListening && hearing != .off { toggleListening() }
        syncStep = .idle
        syncMessage = message
    }

    // MARK: Checking by eye

    /// Clicks every two seconds, and flashes the lights when the click should be heard.
    func startSyncTest() {
        guard syncStep == .idle, showStep == .idle, !isTestingSync else { return }
        stopRecording()
        songPlayer.pause()
        do { try syncPlayer.play(SyncSound.testWave(), repeats: true, isMicrophoneOn: hearing != .off) } catch {
            syncMessage = "The clicks couldn't be played. Try again."
            return
        }
        isTestingSync = true
        lightsBeforeSync = state.capture(name: "", fadeSeconds: 0, fixtureIDs: show.fixtures.map(\.id))
        flash(false)
        syncTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followSyncTest() }
        }
    }

    private func followSyncTest() {
        let length = SyncSound.testLength
        var since = (syncPlayer.time - SyncSound.testClick - speakerDelay).truncatingRemainder(dividingBy: length)
        if since < 0 { since += length }
        let isOn = syncPlayer.isPlaying && since < 0.12
        if isOn != isSyncFlash { flash(isOn) }
    }

    private func flash(_ isOn: Bool) {
        isSyncFlash = isOn
        let white = BlockLook(name: "", red: 1, green: 1, blue: 1)
        edit { state in for light in state.show.fixtures { state.wear(isOn ? white : nil, on: light.id) } }
    }

    func stopSyncTest() {
        guard isTestingSync else { return }
        syncTimer?.invalidate()
        syncTimer = nil
        syncPlayer.stop()
        isTestingSync = false
        isSyncFlash = false
        if let before = lightsBeforeSync { edit { $0.recall(before) } }
        lightsBeforeSync = nil
        showLightsNow()
    }

    // MARK: Shows made before the speaker was synced

    /// How many seconds the open song's show is off, or nil if it's fine.
    var showError: Double? {
        guard let error = song?.showError(delay: speakerDelay), abs(error) > 0.04 else { return nil }
        return error
    }

    func correctShow() {
        let delay = speakerDelay
        gridHistory = []
        changeSong { $0.correctShow(delay: delay) }
        showLightsNow()
    }
}
