import Foundation

/// Finds the speed of music and when its beats land, from sound alone.
///
/// Every 10 ms it measures how much louder the bass, middle and treble just got. Music
/// with a beat makes those jumps at a regular spacing, which is then searched for.
public struct BeatDetector: Sendable {
    public struct Estimate: Equatable, Sendable {
        public var bpm: Double
        /// 0 is no pattern at all and 1 is a perfect one.
        public var confidence: Double
        /// Time from the latest beat to the end of the sound heard so far.
        public var secondsSinceBeat: Double
    }

    public static let slowest = 55.0, fastest = 200.0
    static let hopRate = 100.0
    private static let window = 1000        // 10 s
    private static let updateEvery = 50     // 0.5 s

    /// Half and double speed often fit equally well. The answer nearest to this one wins.
    public var preferredBPM: Double?
    /// Loudness of the latest sound, 0 to 1.
    public private(set) var level = 0.0

    private let hop: Double
    private let lowFactor, midFactor: Float
    private var low1: Float = 0, low2: Float = 0, mid1: Float = 0, mid2: Float = 0
    private var sums = [Float](repeating: 0, count: 3)
    private var count = 0.0
    private var energies: [[Float]] = []
    private var peaks = [Float](repeating: 0, count: 3)
    private var onsets: [Float] = []
    private var sinceUpdate = 0

    public init(sampleRate: Double) {
        hop = sampleRate / Self.hopRate
        func factor(_ hertz: Double) -> Float { Float(1 - exp(-2 * Double.pi * hertz / sampleRate)) }
        lowFactor = factor(150)
        midFactor = factor(2500)
    }

    /// Takes the next piece of sound. Returns a new estimate about twice a second.
    public mutating func process(_ samples: [Float]) -> Estimate? {
        var isDue = false
        for raw in samples {
            let x = raw.isFinite ? raw : 0
            low1 += lowFactor * (x - low1); low2 += lowFactor * (low1 - low2)
            mid1 += midFactor * (x - mid1); mid2 += midFactor * (mid1 - mid2)
            let mid = mid2 - low2, high = x - mid2
            sums[0] += low2 * low2; sums[1] += mid * mid; sums[2] += high * high
            count += 1
            if count >= hop { if finishHop() { isDue = true } }
        }
        return isDue ? estimate() : nil
    }

    private mutating func finishHop() -> Bool {
        let energy = sums.map { $0 / Float(count) }
        count -= hop
        sums = [0, 0, 0]
        level = Double(energy.reduce(0, +)).squareRoot()
        energies.append(energy)
        if energies.count > 5 { energies.removeFirst() }
        guard energies.count == 5 else { return false }
        var onset: Float = 0
        for band in 0..<3 {
            let now = energies[3][band] + energies[4][band]
            let before = energies[0][band] + energies[1][band]
            // Compared with the recent loudest sound, so a quiet room and a loud one look alike.
            peaks[band] = max(peaks[band] * 0.998, now)
            let floor = peaks[band] * 0.01 + 1e-9
            let rise = log((now + floor) / (before + floor))
            onset += max(0, rise) * (band == 0 ? 1.5 : 1)
        }
        onsets.append(onset)
        if onsets.count > Self.window { onsets.removeFirst() }
        sinceUpdate += 1
        guard sinceUpdate >= Self.updateEvery else { return false }
        sinceUpdate = 0
        return true
    }

    private func estimate() -> Estimate? {
        guard onsets.count >= 400 else { return nil }
        let mean = onsets.reduce(0, +) / Float(onsets.count)
        let signal = onsets.map { $0 - mean }
        let maxLag = min(signal.count * 2 / 3, Int(4 * 60 / Self.slowest * Self.hopRate) + 2)

        // How well the sound matches itself after each delay.
        var match = [Double](repeating: 0, count: maxLag + 1)
        signal.withUnsafeBufferPointer { s in
            for lag in 0...maxLag {
                var sum: Float = 0
                for i in lag..<s.count { sum += s[i] * s[i - lag] }
                match[lag] = Double(sum) / Double(s.count - lag)
            }
        }
        guard match[0] > 1e-6 else { return nil }
        func matchAt(_ lag: Double) -> Double? {
            let i = Int(lag)
            guard i + 1 <= maxLag else { return nil }
            let part = lag - Double(i)
            return (match[i] * (1 - part) + match[i + 1] * part) / match[0]
        }

        let center = preferredBPM ?? 118, width = preferredBPM == nil ? 0.7 : 0.35
        var best = (bpm: 0.0, score: 0.0, fit: 0.0)
        var bpm = Self.slowest
        while bpm <= Self.fastest {
            let lag = 60 / bpm * Self.hopRate
            var sum = 0.0, n = 0.0
            for multiple in 1...4 {
                guard let value = matchAt(lag * Double(multiple)) else { break }
                sum += value; n += 1
            }
            let fit = n > 0 ? sum / n : 0
            let distance = log2(bpm / center) / width
            let score = fit * exp(-0.5 * distance * distance)
            if score > best.score { best = (bpm, score, fit) }
            bpm += 0.2
        }
        guard best.score > 0 else { return nil }

        // Slide a row of evenly spaced beats along the sound to see where it lands best.
        let period = 60 / best.bpm * Self.hopRate
        let end = Double(onsets.count - 1)
        var bestOffset = 0.0, bestSum = -Double.infinity
        var offset = 0.0
        while offset < period {
            var sum = 0.0, weight = 1.0, at = end - offset
            while at >= 1 {
                let i = Int(at), part = Float(at - Double(i))
                let here = onsets[i] * (1 - part) + onsets[min(i + 1, onsets.count - 1)] * part
                let near = (onsets[max(0, i - 1)] + onsets[min(i + 1, onsets.count - 1)]) * 0.5
                sum += weight * Double(here + near)
                weight *= 0.95
                at -= period
            }
            if sum > bestSum { bestSum = sum; bestOffset = offset }
            offset += 0.5
        }
        // A jump is only seen once the sound after it is measured.
        let delay = 2.5
        return Estimate(bpm: best.bpm, confidence: min(1, max(0, best.fit)),
                        secondsSinceBeat: (bestOffset + delay) / Self.hopRate)
    }
}

/// Turns estimates that jump about into a steady tempo, and keeps it through quiet parts.
public struct BeatFollower: Sendable {
    public struct Beat: Equatable, Sendable {
        public var bpm: Double
        /// When a beat landed, on the same clock as the times passed to `update`.
        public var time: Double
    }

    /// It takes a clear beat to start following, and less to carry on. Talking stays below both.
    static let confidenceToStart = 0.2, confidenceToContinue = 0.14
    public private(set) var beat: Beat?
    /// True while the music clearly has a beat.
    public private(set) var isFollowing = false
    private var candidate: Beat?
    private var agreements = 0
    private var misses = 0

    public init() {}

    /// `time` is when the sound behind the estimate ended. Returns a beat to follow, if sure.
    public mutating func update(_ estimate: BeatDetector.Estimate, at time: Double) -> Beat? {
        guard estimate.confidence >= (isFollowing ? Self.confidenceToContinue : Self.confidenceToStart) else {
            misses += 1
            agreements = 0
            candidate = nil
            if misses >= 4 { isFollowing = false }
            return nil
        }
        misses = 0
        let new = Beat(bpm: estimate.bpm, time: time - estimate.secondsSinceBeat)
        if let old = beat, let error = Self.error(of: new, from: old) {
            // Small differences are measuring noise, so only move part of the way.
            let bpm = old.bpm + (new.bpm - old.bpm) * 0.3
            beat = Beat(bpm: bpm, time: new.time - error * 0.7)
            agreements = 0
            candidate = nil
            isFollowing = true
            return beat
        }
        // Something different has to be heard three times in a row before it's believed.
        if let last = candidate, Self.error(of: new, from: last) != nil { agreements += 1 } else { agreements = 1 }
        candidate = new
        guard agreements >= 3 else { return nil }
        beat = new
        candidate = nil
        agreements = 0
        isFollowing = true
        return new
    }

    /// Forgets the tempo, for a new song or a correction by hand.
    public mutating func reset() { self = BeatFollower() }

    /// Seconds between a new beat and where the old ones predict it, or nil if they disagree.
    private static func error(of new: Beat, from old: Beat) -> Double? {
        guard abs(new.bpm / old.bpm - 1) < 0.04 else { return nil }
        let period = 60 / old.bpm
        let steps = (new.time - old.time) / period
        let error = steps - steps.rounded()
        return abs(error) < 0.18 ? error * period : nil
    }
}

/// Measures the speed of a whole recording. Every beat in it counts, so the result is
/// exact enough to stay in time from start to end.
public struct BeatMeter: Sendable {
    private var detector: BeatDetector
    private var follower = BeatFollower()
    private var beats: [BeatFollower.Beat] = []
    private let sampleRate: Double
    private var heard = 0

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        detector = BeatDetector(sampleRate: sampleRate)
    }

    public mutating func process(_ samples: [Float]) {
        // Small pieces keep the time of each estimate exact.
        for start in stride(from: 0, to: samples.count, by: 1024) {
            let end = min(start + 1024, samples.count)
            heard += end - start
            if let estimate = detector.process(Array(samples[start..<end])),
               let beat = follower.update(estimate, at: Double(heard) / sampleRate) {
                beats.append(beat)
            }
        }
    }

    /// The speed and the time of the first beat, or nil if there's no steady beat.
    public func result() -> (bpm: Double, firstBeat: Double)? {
        guard beats.count >= 10 else { return nil }
        let middle = beats.map(\.bpm).sorted()[beats.count / 2]
        let times = beats.filter { abs($0.bpm / middle - 1) < 0.03 }.map(\.time)
        guard times.count >= 10, times.count * 2 >= beats.count else { return nil }

        // Wrap the song around a circle, twice per beat. At the right speed the beats pile up in one
        // place, even if some were heard on the "and" halfway between two beats.
        func pile(_ bpm: Double) -> (size: Double, angle: Double) {
            var x = 0.0, y = 0.0
            for time in times {
                let angle = 4 * Double.pi * time * bpm / 60
                x += cos(angle); y += sin(angle)
            }
            return ((x * x + y * y).squareRoot() / Double(times.count), atan2(y, x))
        }
        var best = (bpm: middle, size: 0.0)
        for step in -200...200 {
            let bpm = middle * (1 + Double(step) * 0.0001)
            let size = pile(bpm).size
            if size > best.size { best = (bpm, size) }
        }
        // Anything less means the song's own timing wanders, so no single speed would fit.
        guard best.size > 0.93 else { return nil }
        var turn = pile(best.bpm).angle / (4 * Double.pi)
        // Most of them were heard on the beat, not on the "and".
        let onBeat = times.filter { time in
            let place = time * best.bpm / 60 - turn
            return abs(place - place.rounded()) < 0.25
        }.count
        if onBeat * 2 < times.count { turn += 0.5 }
        return (best.bpm, (turn < 0 ? turn + 1 : turn) * 60 / best.bpm)
    }
}
