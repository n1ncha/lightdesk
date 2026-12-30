import Foundation

/// Part of a song, such as a chorus. It lasts until the next section starts.
public struct SongSection: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Seconds from the start of the song.
    public var start: Double
    /// With neither a scene nor a trick, the lights carry on as they were.
    public var sceneID: UUID?
    public var trick: EffectKind?
    /// Lights with fixed colors change with the notes of the tune.
    public var followsTune: Bool?
    /// The Mini Kinta colors those notes go through, or nil for the usual ones.
    public var kintaColors: [Int]?
    public var kintaSpeed: KintaSpeed?

    public init(id: UUID = UUID(), name: String, start: Double, sceneID: UUID? = nil, trick: EffectKind? = nil) {
        self.id = id; self.name = name; self.start = start; self.sceneID = sceneID; self.trick = trick
    }
}

/// A song in the Apple Music library.
public struct LibraryItem: Codable, Equatable, Sendable {
    /// The library's number for it on this iPad.
    public var id: String
    /// Apple Music's number for it, which is the same on every iPad.
    public var storeID: String?

    public init(id: String, storeID: String? = nil) {
        self.id = id
        self.storeID = storeID.flatMap { Self.isStoreID($0) ? $0 : nil }
    }

    static func isStoreID(_ text: String) -> Bool {
        (1...40).contains(text.utf8.count) && text != "0" && text.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46
        }
    }

    var isValid: Bool { UInt64(id) != nil && (storeID.map(Self.isStoreID) ?? true) }
}

/// A YouTube video, a music file or an Apple Music song, and what the lights do during it.
public struct Song: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    /// A song has one of these three.
    public var videoID: String?
    public var audioFile: String?
    public var libraryItem: LibraryItem?
    /// The song's speed, and the time of a beat that counts as "1".
    public var bpm: Double?
    public var beatOne: Double?
    /// True when the speed was measured from the whole file, so it beats anything heard or tapped.
    public private(set) var isMeasured: Bool?
    /// What was heard when the app made a show for it, and the scenes that show uses.
    public var analysis: SongAnalysis?
    /// The speaker delay that was set when the song was heard through the microphone.
    public var heardDelay: Double?
    public var madeSceneIDs: [UUID]?
    public var idea: Int?
    public var grid: SongGrid?
    /// Looks the app made while filling the grid, as they were then.
    public var madeLooks: [BlockLook]?
    /// Always in order of start time.
    public internal(set) var sections: [SongSection]

    public init(id: UUID = UUID(), title: String, videoID: String? = nil, audioFile: String? = nil,
                libraryItem: LibraryItem? = nil, bpm: Double? = nil, sections: [SongSection] = []) {
        self.id = id; self.title = title; self.videoID = videoID; self.audioFile = audioFile
        self.libraryItem = libraryItem; self.bpm = bpm
        self.sections = sections.sorted { $0.start < $1.start }
    }

    /// Finds the video in any kind of YouTube link, or a bare video ID.
    public static func videoID(from text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isVideoID(text) { return text }
        guard let link = URLComponents(string: text.contains("://") ? text : "https://" + text),
              let host = link.host?.lowercased() else { return nil }
        let path = link.path.split(separator: "/").map(String.init)
        var found: String?
        if host == "youtu.be" {
            found = path.first
        } else if host == "youtube.com" || host.hasSuffix(".youtube.com") {
            if path.first == "watch" {
                found = link.queryItems?.first { $0.name == "v" }?.value
            } else if path.count >= 2, ["shorts", "embed", "live", "v"].contains(path[0]) {
                found = path[1]
            }
        }
        return found.flatMap { isVideoID($0) ? $0 : nil }
    }

    static func isVideoID(_ text: String) -> Bool {
        text.utf8.count == 11 && text.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    /// Only plain names, so a file from a backup can't point outside the app's folder.
    static func isFileName(_ text: String) -> Bool {
        text.utf8.count <= 80 && !text.hasPrefix(".") && !text.isEmpty && text.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46
        }
    }

    var isValid: Bool {
        [videoID != nil, audioFile != nil, libraryItem != nil].filter { $0 }.count == 1
            && (libraryItem?.isValid ?? true)
            && (analysis?.isValid ?? true)
            && (grid?.isValid ?? true)
            && (heardDelay.map { (0...10).contains($0) } ?? true)
            && (videoID.map(Self.isVideoID) ?? true)
            && (audioFile.map(Self.isFileName) ?? true)
            && sections.allSatisfy { $0.start.isFinite && $0.start >= 0 && KintaColor.isValid($0.kintaColors) }
            && (bpm.map { (20...240).contains($0) } ?? true)
            && (beatOne.map { $0.isFinite && abs($0) < 1e6 } ?? true)
    }

    // MARK: Sections

    public func section(at time: Double) -> SongSection? { sections.last { $0.start <= time } }

    public mutating func add(_ section: SongSection) {
        sections.append(section)
        sections.sort { $0.start < $1.start }
    }

    public mutating func replaceSections(_ new: [SongSection]) { sections = new.sorted { $0.start < $1.start } }

    /// How far a show made by ear is off, now that the speaker's delay is known better.
    public func showError(delay: Double) -> Double {
        guard analysis != nil, audioFile == nil else { return 0 }
        return (heardDelay ?? 0) - delay
    }

    /// Moves everything that was heard to where it really is in the song.
    public mutating func correctShow(delay: Double) {
        let seconds = showError(delay: delay)
        guard seconds != 0 else { return }
        analysis = analysis?.moved(by: seconds)
        for i in sections.indices where sections[i].start > 0 { sections[i].start = max(0, sections[i].start + seconds) }
        sections.sort { $0.start < $1.start }
        grid?.shift(by: seconds)
        beatOne = beatOne.map { $0 + seconds }
        heardDelay = delay
    }

    public mutating func change(_ id: UUID, _ body: (inout SongSection) -> Void) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        body(&sections[i])
        sections[i].start = max(0, sections[i].start)
        sections.sort { $0.start < $1.start }
    }

    public mutating func removeSection(_ id: UUID) { sections.removeAll { $0.id == id } }

    // MARK: Beat

    /// Beats since "1", or nil until the song's speed is known.
    public func beats(at time: Double) -> Double? {
        guard let bpm, let beatOne else { return nil }
        return (time - beatOne) * bpm / 60
    }

    public mutating func setMeasured(bpm new: Double, firstBeat: Double) {
        guard new.isFinite, firstBeat.isFinite, (20...240).contains(new) else { return }
        bpm = new
        beatOne = firstBeat
        isMeasured = true
    }

    /// Uses a newly measured beat, but keeps an earlier choice of "1" and of half or double speed.
    public mutating func takeBeat(bpm new: Double, firstBeat: Double) {
        let oldBPM = bpm, oldOne = beatOne
        var speed = new
        if let oldBPM {
            for factor in [0.5, 2] where abs(new * factor / oldBPM - 1) < 0.05 { speed = new * factor }
        }
        setMeasured(bpm: speed, firstBeat: firstBeat)
        if let oldOne { setOne(at: oldOne, bpm: speed) }
    }

    public mutating func setTapped(bpm new: Double, at time: Double) {
        bpm = new
        beatOne = time
        isMeasured = nil
    }

    /// Makes the beat at `time` count as "1". Measured beats are more exact than a finger, so it moves to the nearest.
    public mutating func setOne(at time: Double, bpm fallback: Double) {
        if isMeasured == true, let bpm, let count = beats(at: time) {
            beatOne = time - (count - count.rounded()) * 60 / bpm
        } else {
            bpm = bpm ?? fallback
            beatOne = time
        }
    }

    public func canScale(_ factor: Double) -> Bool { bpm.map { (40...240).contains($0 * factor) } ?? false }

    /// For when the speed came out as half or double.
    public mutating func scale(_ factor: Double) {
        if canScale(factor), let old = bpm { bpm = old * factor }
    }

    /// Takes in a beat heard at `time`. The further apart two beats are, the more exactly
    /// they give the speed, so it keeps improving and stays in time to the end of the song.
    public mutating func learn(bpm heard: Double, beatAt time: Double) {
        guard isMeasured != true, heard.isFinite, time.isFinite, (20...240).contains(heard) else { return }
        if let old = bpm, let one = beatOne, let count = beats(at: time), abs(heard / old - 1) < 0.02,
           abs(count - count.rounded()) < 0.25 {
            guard abs(count) >= 16 else { return }
            let better = count.rounded() * 60 / (time - one)
            // Tiny changes are left alone, because each one saves the show again.
            if abs(better - old) > 0.02, (20...240).contains(better) { bpm = better }
        } else {
            bpm = heard
            beatOne = time
        }
    }
}

/// Knows where a video is between its reports, which arrive unevenly and a little late.
public struct SongClock: Sendable {
    /// Without news for this long the video must be stuck, for example on an advert.
    static let patience = 0.6
    /// Falling back less than this is a hiccup, not somebody moving in the song.
    static let hiccup = 1.0

    public private(set) var isPlaying = false
    private var rate = 1.0
    private var time = 0.0
    private var host = 0.0
    private var lastReport = -1.0
    private var lastNews = 0.0
    /// After a fix the song waits here until it catches up, instead of going back.
    private var floor = -Double.infinity

    public init() {}

    public mutating func report(time new: Double, isPlaying playing: Bool, rate newRate: Double = 1, at now: Double) {
        guard new.isFinite, newRate.isFinite else { return }
        let expected = counted(at: now), shown = position(at: now)
        let isNews = new != lastReport
        if isNews { lastReport = new; lastNews = now }
        let error = new - expected
        if !playing || !isPlaying || newRate != rate || abs(error) > 0.35 {
            guard isNews || !playing || !isPlaying else { return }
            let isHiccup = playing && isPlaying && newRate == rate && new < shown && shown - new < Self.hiccup
            time = new
            floor = isHiccup ? shown : -.infinity
            if playing && !isPlaying { lastNews = now }
        } else {
            guard isNews else { return }
            // Reports can only be late, so one that is ahead is trusted more.
            time = expected + error * (error > 0 ? 0.3 : 0.1)
            floor = shown
        }
        host = now
        isPlaying = playing
        rate = newRate
    }

    public func position(at now: Double) -> Double {
        isPlaying && now >= host ? max(floor, counted(at: now)) : counted(at: now)
    }

    private func counted(at now: Double) -> Double {
        isPlaying ? time + (min(now, lastNews + Self.patience) - host) * rate : time
    }
}
