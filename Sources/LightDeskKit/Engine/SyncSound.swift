import Foundation

/// Clicks that measure how late a speaker plays, as wireless ones do.
public enum SyncSound {
    /// The gaps are all different, so the clicks can only line up in one way.
    public static let clicks: [Double] = [1.6, 2.1, 2.8, 3.4, 4.3, 4.85, 5.65, 6.3, 7.05, 7.55, 8.4]
    public static let length = 9.0
    public static let longestDelay = 3.0
    /// The test sound repeats, with one click each time.
    public static let testLength = 2.0
    public static let testClick = 0.5

    private static let hertz = 2500.0
    private static let clickLength = 0.03

    /// Two early clicks wake up speakers that sleep when it's quiet.
    public static func measuringWave() -> Data { wave([0.3, 0.9] + clicks, length: length) }
    public static func testWave() -> Data { wave([testClick], length: testLength) }

    private static func wave(_ times: [Double], length: Double) -> Data {
        let rate = 22050
        var samples = [Int16](repeating: 0, count: Int(length * Double(rate)))
        // A hiss too soft to notice, so that the speaker stays awake.
        var seed: UInt32 = 1
        for i in samples.indices {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            samples[i] = Int16(seed >> 26) - 32
        }
        for time in times {
            let first = Int(time * Double(rate)), count = Int(clickLength * Double(rate))
            for i in 0..<count where first + i < samples.count {
                let t = Double(i) / Double(rate)
                let edge = min(1, t / 0.002, (clickLength - t) / 0.002)
                samples[first + i] = Int16(sin(2 * Double.pi * hertz * t) * edge * 22000)
            }
        }
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func add(_ number: Int, bytes: Int) { for i in 0..<bytes { data.append(UInt8((number >> (8 * i)) & 255)) } }
        add("RIFF"); add(36 + samples.count * 2, bytes: 4); add("WAVEfmt "); add(16, bytes: 4)
        add(1, bytes: 2); add(1, bytes: 2); add(rate, bytes: 4); add(rate * 2, bytes: 4); add(2, bytes: 2); add(16, bytes: 2)
        add("data"); add(samples.count * 2, bytes: 4)
        for s in samples { add(Int(UInt16(bitPattern: s)), bytes: 2) }
        return data
    }

    /// How late the clicks were heard, or nil if they can't be made out.
    /// `soundStart` is when the player began, in seconds from the start of the recording.
    public static func delay(in recording: SongRecorder, soundStart: Double) -> Double? {
        // The strength of the click's pitch, 400 times a second.
        let rate = recording.rate, samples = recording.samples
        let size = max(1, Int(rate / 400)), step = Double(size) / rate
        let turn = 2 * Double.pi * hertz / rate
        var strength: [Double] = []
        strength.reserveCapacity(samples.count / size)
        for block in 0..<(samples.count / size) {
            var x = 0.0, y = 0.0
            for i in (block * size)..<((block + 1) * size) {
                let s = Double(samples[i]), angle = turn * Double(i)
                x += s * cos(angle); y += s * sin(angle)
            }
            strength.append((x * x + y * y).squareRoot() / Double(size))
        }
        var sums = [0.0]
        for s in strength { sums.append(sums[sums.count - 1] + s) }
        func mean(_ from: Double, _ to: Double) -> Double? {
            let a = Int((from / step).rounded()), b = Int((to / step).rounded())
            guard a >= 0, b <= strength.count, b > a else { return nil }
            return (sums[b] - sums[a]) / Double(b - a)
        }
        /// How much each click stands out from the moment before it, if the delay were `late`.
        func fit(_ late: Double) -> (score: Double, clear: Int, power: Double) {
            var score = 0.0, clear = 0, power = 0.0
            for click in clicks {
                let at = soundStart + click + late
                guard let on = mean(at, at + clickLength), let before = mean(at - 0.06, at - 0.015) else { continue }
                let rise = min(5, max(-1, log((on + 1e-7) / (before + 1e-7))))
                score += rise
                power += on
                if rise > 0.7 { clear += 1 }
            }
            return (score / Double(clicks.count), clear, power)
        }
        let tries = stride(from: -0.05, through: longestDelay, by: step).map { ($0, fit($0)) }
        guard let best = tries.max(by: { $0.1.score < $1.1.score }), best.1.score > 1, best.1.clear * 10 >= clicks.count * 6 else { return nil }
        let other = tries.filter { abs($0.0 - best.0) > 0.08 }.map(\.1.score).max() ?? 0
        guard best.1.score - other > 0.4 else { return nil }
        let exact = tries.filter { abs($0.0 - best.0) < 0.03 }.max { $0.1.power < $1.1.power } ?? best
        return max(0, exact.0)
    }
}
