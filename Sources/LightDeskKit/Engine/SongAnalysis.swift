import Foundation

/// What was heard in a song: its parts, and the notes of the tune.
public struct SongAnalysis: Codable, Equatable, Sendable {
    public enum Level: Int, Codable, Sendable { case quiet, steady, big }

    public struct Part: Codable, Equatable, Sendable {
        public var start: Double
        public var level: Level
        public init(start: Double, level: Level) { self.start = start; self.level = level }
    }

    /// A new note from singing, a guitar, keys and so on, but not drums or bass.
    public struct Note: Codable, Equatable, Sendable {
        public var time: Double
        /// 0 is this song's lowest and 1 its highest.
        public var pitch: Double
        public init(time: Double, pitch: Double) { self.time = time; self.pitch = pitch }
    }

    public var parts: [Part]
    public var notes: [Note]
    /// When the sound stops.
    public var end: Double

    public init(parts: [Part], notes: [Note], end: Double) { self.parts = parts; self.notes = notes; self.end = end }

    var isValid: Bool {
        end.isFinite && parts.count <= 100 && notes.count <= 20_000
            && parts.allSatisfy { $0.start.isFinite && $0.start >= 0 }
            && notes.allSatisfy { $0.time.isFinite && $0.pitch.isFinite }
    }

    /// For a recording that began partway into the song.
    public func moved(by seconds: Double) -> SongAnalysis {
        var new = self
        for i in new.parts.indices where i > 0 { new.parts[i].start = max(0, new.parts[i].start + seconds) }
        for i in new.notes.indices { new.notes[i].time += seconds }
        new.end += seconds
        return new
    }

    /// The last note in a stretch of time, not counting its very start.
    public func note(after start: Double, upTo now: Double) -> Note? { notes.last { $0.time <= now && $0.time > start } }

    /// Whether a note is high compared with the ones around it, so quiet low verses have high notes too.
    public func isHigh(_ note: Note) -> Bool {
        guard let i = notes.firstIndex(where: { $0.time >= note.time }) else { return note.pitch >= 0.5 }
        let near = notes[max(0, i - 6)...min(notes.count - 1, i + 6)].map(\.pitch).sorted()
        let middle = (near[(near.count - 1) / 2] + near[near.count / 2]) / 2
        return note.pitch == middle ? note.pitch >= 0.5 : note.pitch > middle
    }
}

/// Keeps a small copy of a song's sound, just good enough to study.
public struct SongRecorder: Sendable {
    public static let longest = 15 * 60.0
    public private(set) var samples: [Float] = []
    public let rate: Double
    private let factor: Int
    private let smoothing: Float
    private var a: Float = 0, b: Float = 0, sum: Float = 0
    private var count = 0

    public init(sampleRate: Double) {
        factor = max(1, Int((sampleRate / 12000).rounded()))
        rate = sampleRate / Double(factor)
        smoothing = factor == 1 ? 1 : Float(1 - exp(-2 * Double.pi * 5000 / sampleRate))
    }

    public mutating func add(_ sound: [Float]) {
        guard Double(samples.count) < Self.longest * rate else { return }
        for x in sound {
            a += smoothing * ((x.isFinite ? x : 0) - a)
            b += smoothing * (a - b)
            sum += b
            count += 1
            if count == factor {
                samples.append(sum / Float(factor))
                sum = 0
                count = 0
            }
        }
    }

    public var seconds: Double { Double(samples.count) / rate }
}

extension SongAnalysis {
    private static let size = 1024, hop = 512
    private static let bands = [3..<12, 12..<34, 34..<85, 85..<213, 213..<480]
    private static let tune = 17..<170   // About 200 to 2000 Hz

    /// Studies a recording. `beat` lets parts start exactly on a beat.
    public init?(_ recorder: SongRecorder, beat: (bpm: Double, firstBeat: Double)?) {
        let samples = recorder.samples, rate = recorder.rate
        let frames = (samples.count - Self.size) / Self.hop + 1
        let step = Double(Self.hop) / rate
        guard frames > 0, recorder.seconds >= 20 else { return nil }
        func time(_ frame: Int) -> Double { (Double(frame) * Double(Self.hop) + Double(Self.size) / 2) / rate }

        // Loudness of five ranges from bass to treble, and the strength of each pitch.
        var loud = [[Float]](), pitches = [[Float]]()
        loud.reserveCapacity(frames); pitches.reserveCapacity(frames)
        var fft = FFT(size: Self.size)
        for f in 0..<frames {
            let power = fft.power(samples, from: f * Self.hop)
            loud.append(Self.bands.map { range in
                var sum: Float = 0
                for i in range { sum += power[i] }
                return sum
            })
            pitches.append(Self.tune.map { power[$0].squareRoot() })
        }
        let totals = loud.map { $0.reduce(0, +) }
        guard let peak = totals.max(), peak > 1e-7 else { return nil }
        let first = totals.firstIndex { $0 > peak * 1e-4 } ?? 0
        let last = totals.lastIndex { $0 > peak * 1e-4 } ?? frames - 1
        end = min(recorder.seconds, time(last) + step)
        guard end - time(first) > 15 else { return nil }

        let peaks = (0..<5).map { band in max(1e-9, loud.map { $0[band] }.max() ?? 0) }
        // In steps of 10 dB, down to a floor 40 dB below that range's loudest moment.
        let shape = loud.map { frame in (0..<5).map { log10(max(1e-4, frame[$0] / peaks[$0])) } }

        parts = Self.findParts(shape, totals: totals, range: first...last, step: step, offset: time(0), beat: beat)
        notes = Self.findNotes(pitches, range: first...last, step: step, offset: time(0), beat: beat)
    }

    // MARK: Parts

    private static func mean(_ rows: ArraySlice<[Float]>) -> [Float] {
        var sum = [Float](repeating: 0, count: 5)
        for row in rows { for i in 0..<5 { sum[i] += row[i] } }
        return sum.map { $0 / Float(max(1, rows.count)) }
    }

    private static func distance(_ a: [Float], _ b: [Float]) -> Float {
        var sum: Float = 0
        for i in 0..<5 {
            let d: Float = a[i] - b[i]
            sum += d * d
        }
        return sum.squareRoot()
    }

    private static func findParts(_ shape: [[Float]], totals: [Float], range: ClosedRange<Int>, step: Double, offset: Double,
                                  beat: (bpm: Double, firstBeat: Double)?) -> [Part] {
        // Compare the 8 seconds before and after each moment. A new part sounds different.
        let half = Int(8 / step), closer = Int(6 / step), gap = Int(8 / step)
        func change(_ at: Int, _ width: Int) -> Float {
            let from = max(range.lowerBound, at - width), to = min(range.upperBound, at + width)
            guard at - from > width / 3, to - at > width / 3 else { return 0 }
            return distance(mean(shape[from..<at]), mean(shape[at..<to]))
        }
        var changes: [(at: Int, size: Float)] = []
        for at in stride(from: range.lowerBound, to: range.upperBound, by: 6) { changes.append((at, change(at, half))) }
        let sizes = changes.map(\.size)
        let usual = sizes.reduce(0, +) / Float(max(1, sizes.count))
        let enough = max(0.18, usual * 1.1)
        var cuts: [Int] = []
        for c in changes.sorted(by: { $0.size > $1.size }) where c.size > enough && cuts.count < 13 {
            guard cuts.allSatisfy({ abs($0 - c.at) >= gap }),
                  c.at - range.lowerBound > gap / 2, range.upperBound - c.at > gap / 2 else { continue }
            cuts.append(c.at)
        }

        // Then find the exact moment close by, on a beat if they're known.
        let exact = cuts.map { cut -> Double in
            let near = offset + Double(cut) * step, reach = 2.5
            var choices: [Double] = []
            if let beat {
                let period = 60 / beat.bpm
                let from = ((near - reach - beat.firstBeat) / period).rounded(.up)
                let to = ((near + reach - beat.firstBeat) / period).rounded(.down)
                for n in stride(from: from, through: to, by: 1) { choices.append(beat.firstBeat + n * period) }
            } else {
                choices = stride(from: near - reach, through: near + reach, by: step * 2).map { $0 }
            }
            return choices.max { x, y in
                change(Int((x - offset) / step), closer) < change(Int((y - offset) / step), closer)
            } ?? near
        }.sorted()

        var starts = [0.0]
        // The last few seconds are often just the sound fading away.
        let close = offset + Double(range.upperBound) * step - 5
        for time in exact where time - (starts.last ?? 0) > 4 && time < close { starts.append(time) }

        // Compare each part's loudness with the rest of this song.
        let volumes = starts.indices.map { i -> Float in
            let from = min(range.upperBound, max(range.lowerBound, Int((starts[i] - offset) / step)))
            let to = i + 1 < starts.count ? min(range.upperBound, Int((starts[i + 1] - offset) / step)) : range.upperBound
            guard to > from else { return -6 }
            let row = mean(shape[from..<to])
            // Drums and cymbals make a part feel big, so bass and treble count extra.
            let edges: Float = (row[0] + row[4]) * 1.5
            let center: Float = row[1] + row[2] + row[3]
            return (edges + center) / 6
        }
        let low = volumes.min() ?? 0, high = volumes.max() ?? 0
        return starts.indices.map { i in
            guard high - low > 0.15 else { return Part(start: starts[i], level: i % 2 == 0 ? .steady : .big) }
            let place = (volumes[i] - low) / (high - low)
            return Part(start: starts[i], level: place < 0.33 ? .quiet : place < 0.7 ? .steady : .big)
        }
    }

    // MARK: Notes

    private static func middle(_ a: Float, _ b: Float, _ c: Float) -> Float { max(min(a, b), min(max(a, b), c)) }

    private static func findNotes(_ pitches: [[Float]], range: ClosedRange<Int>, step: Double, offset: Double,
                                  beat: (bpm: Double, firstBeat: Double)?) -> [Note] {
        let bins = tune.count
        guard range.count > 20 else { return [] }
        // A note rings on, while a drum is over in a moment. The middle of three frames in a row
        // keeps the first and drops the second.
        var held = [[Float]](repeating: [Float](repeating: 0, count: bins), count: pitches.count)
        for f in range.lowerBound..<max(range.lowerBound, range.upperBound - 3) {
            for b in 0..<bins { held[f][b] = middle(pitches[f][b], pitches[f + 1][b], pitches[f + 2][b]) }
        }
        var rises = [Float](repeating: 0, count: pitches.count), centers = [Float](repeating: 0, count: pitches.count)
        for f in (range.lowerBound + 3)..<max(range.lowerBound + 3, range.upperBound - 3) {
            var sum: Float = 0
            var rise = [Float](repeating: 0, count: bins)
            for b in 1..<(bins - 1) {
                // Sliding between neighboring pitches isn't a new note.
                let before = max(held[f - 2][b - 1], held[f - 2][b], held[f - 2][b + 1])
                rise[b] = max(0, held[f][b] - before)
                sum += rise[b]
            }
            rises[f] = sum
            // A note also sounds at two and three times its pitch, so look for all three together.
            // Starting above 300 Hz skips most chords.
            var strongest: Float = 0, at = 0
            for b in (26 - tune.lowerBound)..<(100 - tune.lowerBound) {
                let bin = b + tune.lowerBound
                var score: Float = rise[b]
                let second = bin * 2 - tune.lowerBound, third = bin * 3 - tune.lowerBound
                if second < bins { score += rise[second] * 0.6 }
                if third < bins { score += rise[third] * 0.4 }
                if score > strongest { strongest = score; at = bin }
            }
            centers[f] = Float(at)
        }

        let around = Int(3 / step)
        var found: [(time: Double, center: Float)] = []
        for f in (range.lowerBound + 3)..<max(range.lowerBound + 3, range.upperBound - 3) {
            let here = rises[f]
            guard here > 0, here >= rises[f - 1], here >= rises[f - 2], here > rises[f + 1], here > rises[f + 2] else { continue }
            let from = max(range.lowerBound, f - around), to = min(range.upperBound, f + around)
            var sum: Float = 0
            for i in from...to { sum += rises[i] }
            guard here > sum / Float(to - from + 1) * 1.6 else { continue }
            var time = offset + Double(f) * step
            if let beat {
                // Notes nearly always land on a quarter of a beat.
                let grid = 60 / beat.bpm / 4
                let near = beat.firstBeat + ((time - beat.firstBeat) / grid).rounded() * grid
                if abs(near - time) < 0.06 { time = near }
            }
            // Leave time between them, so the lights never flash quickly.
            if let last = found.last, time - last.time < ShowMaker.shortestChange { continue }
            found.append((time, centers[f]))
        }
        let order = found.map(\.center).sorted()
        return found.map { note in
            let below = order.firstIndex { $0 >= note.center } ?? 0
            return Note(time: note.time, pitch: Double(below) / Double(max(1, order.count - 1)))
        }
    }
}

/// Splits a moment of sound into its pitches.
private struct FFT {
    let size: Int
    private let window: [Float], cosines: [Float], sines: [Float], order: [Int]
    private var re: [Float], im: [Float]

    init(size: Int) {
        self.size = size
        let turn: Double = 2 * Double.pi / Double(size)
        var window: [Float] = [], cosines: [Float] = [], sines: [Float] = []
        for i in 0..<size {
            let angle: Double = turn * Double(i)
            window.append(Float(0.5 - 0.5 * cos(angle)))
            if i < size / 2 {
                cosines.append(Float(cos(angle)))
                sines.append(Float(-sin(angle)))
            }
        }
        self.window = window; self.cosines = cosines; self.sines = sines
        let bits = size.trailingZeroBitCount
        order = (0..<size).map { n in
            var x = n, r = 0
            for _ in 0..<bits { r = (r << 1) | (x & 1); x >>= 1 }
            return r
        }
        re = [Float](repeating: 0, count: size)
        im = re
    }

    mutating func power(_ samples: [Float], from start: Int) -> [Float] {
        for i in 0..<size { re[i] = samples[start + order[i]] * window[order[i]]; im[i] = 0 }
        let n = size
        re.withUnsafeMutableBufferPointer { re in
            im.withUnsafeMutableBufferPointer { im in
                cosines.withUnsafeBufferPointer { cosines in
                    sines.withUnsafeBufferPointer { sines in
                        var half = 1
                        while half < n {
                            let jump = n / (half * 2)
                            var group = 0
                            while group < n {
                                var k = 0
                                while k < half {
                                    let c = cosines[k * jump], s = sines[k * jump]
                                    let p = group + k, q = p + half
                                    let x = re[q] * c - im[q] * s, y = re[q] * s + im[q] * c
                                    re[q] = re[p] - x; im[q] = im[p] - y
                                    re[p] += x; im[p] += y
                                    k += 1
                                }
                                group += half * 2
                            }
                            half *= 2
                        }
                    }
                }
            }
        }
        var result = [Float](repeating: 0, count: n / 2)
        let scale: Float = 1 / Float(n)
        for i in 0..<(n / 2) {
            let x: Float = re[i], y: Float = im[i]
            result[i] = (x * x + y * y) * scale
        }
        return result
    }
}
