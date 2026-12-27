import Foundation

typealias Color = SIMD3<Double> // linear light, 0...1

/// Downscaled BGRA screen capture.
struct Frame {
    let width: Int, height: Int, stride: Int
    let data: [UInt8]

    private static let toLinear: [Double] = (0...255).map { pow(Double($0) / 255, 2.2) }

    @inline(__always) func raw(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double) {
        let i = y * stride + x * 4
        return (Double(data[i + 2]) / 255, Double(data[i + 1]) / 255, Double(data[i]) / 255)
    }

    func average(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Color {
        let xs = max(0, Int(x0 * Double(width)))..<min(width, max(Int(x0 * Double(width)) + 1, Int(x1 * Double(width))))
        let ys = max(0, Int(y0 * Double(height)))..<min(height, max(Int(y0 * Double(height)) + 1, Int(y1 * Double(height))))
        var sum = Color.zero, count = 0.0
        for y in Swift.stride(from: ys.lowerBound, to: ys.upperBound, by: 2) {
            for x in Swift.stride(from: xs.lowerBound, to: xs.upperBound, by: 2) {
                let i = y * stride + x * 4
                sum += Color(Self.toLinear[Int(data[i + 2])], Self.toLinear[Int(data[i + 1])], Self.toLinear[Int(data[i])])
                count += 1
            }
        }
        return count > 0 ? sum / count : .zero
    }

    /// Share of sampled pixels in a normalised rect that satisfy a predicate.
    func fraction(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double,
                  _ match: (_ hue: Double, _ sat: Double, _ value: Double) -> Bool) -> Double {
        var hits = 0, total = 0
        for y in Swift.stride(from: Int(y0 * Double(height)), to: Int(y1 * Double(height)), by: 3) {
            for x in Swift.stride(from: Int(x0 * Double(width)), to: Int(x1 * Double(width)), by: 3) {
                let p = raw(x, y), c = hsv(p.r, p.g, p.b)
                total += 1
                if match(c.h, c.s, c.v) { hits += 1 }
            }
        }
        return total > 0 ? Double(hits) / Double(total) : 0
    }
}

func hsv(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
    let hi = max(r, g, b), delta = hi - min(r, g, b)
    guard delta > 0 else { return (0, 0, hi) }
    var h = hi == r ? (g - b) / delta : hi == g ? 2 + (b - r) / delta : 4 + (r - g) / delta
    if h < 0 { h += 6 }
    return (h * 60, delta / hi, hi)
}

/// Reads Minecraft state from pixels, because the vanilla game exposes no API for it.
struct GameDetector {
    enum State: Equatable { case none, freezing, underwater, boss(Double), experience }

    private(set) var state = State.none
    private var frost = 0, water = 0, bossSeen = 0, bossMissing = 0
    private var bossHealth = 1.0
    private var experienceUntil = 0.0

    private static let confirmFrames = 4
    private static let experienceSeconds = 2.2
    private static let defeatedBelow = 0.2

    mutating func update(_ frame: Frame, now: Double) {
        if let health = Self.bossHealth(frame) {
            bossSeen = min(bossSeen + 1, 10)
            bossMissing = 0
            bossHealth = health
        } else {
            bossMissing += 1
            if bossMissing == Self.confirmFrames {
                if bossSeen >= Self.confirmFrames, bossHealth < Self.defeatedBelow {
                    experienceUntil = now + Self.experienceSeconds
                }
                bossSeen = 0
            }
        }
        frost = Self.step(frost, Self.isFrozen(frame))
        water = Self.step(water, Self.isUnderwater(frame))

        if bossSeen >= Self.confirmFrames { state = .boss(bossHealth) }
        else if now < experienceUntil { state = .experience }
        else if frost >= Self.confirmFrames { state = .freezing }
        else if water >= Self.confirmFrames { state = .underwater }
        else { state = .none }
    }

    private static func step(_ counter: Int, _ on: Bool) -> Int { on ? min(counter + 1, 8) : max(counter - 1, 0) }

    /// The boss bar is a horizontally centred, thin purple or pink strip: bright while filled, dark when spent.
    static func bossHealth(_ f: Frame) -> Double? {
        let mid = f.width / 2, gap = max(2, f.width / 160)
        var best: (length: Int, health: Double)?
        for y in max(1, f.height / 100)..<(f.height * 14 / 100) {
            func bar(_ x: Int) -> Double? {
                let p = f.raw(x, y), c = hsv(p.r, p.g, p.b)
                return (255...325).contains(c.h) && c.s > 0.4 && c.v > 0.12 ? c.v : nil
            }
            func extent(_ direction: Int) -> Int {
                var x = mid, last = mid, misses = 0
                while x > 0, x < f.width - 1, misses <= gap {
                    if bar(x) != nil { last = x; misses = 0 } else { misses += 1 }
                    x += direction
                }
                return last
            }
            let left = extent(-1), right = extent(1), length = right - left
            guard length > f.width * 15 / 100, length < f.width * 70 / 100,
                  abs((left + right) / 2 - mid) < f.width * 3 / 100 else { continue }
            if let best, best.length >= length { continue }
            let values = (left...right).map { bar($0) ?? 0 }
            let peak = values.max() ?? 0
            let filled = values.lastIndex { $0 > max(0.4, peak * 0.62) }
            best = (length, filled.map { Double($0 + 1) / Double(values.count) } ?? 0)
        }
        return best?.health
    }

    /// Powder-snow overlay: icy pixels in all four corners but not in the middle.
    static func isFrozen(_ f: Frame) -> Bool {
        func icy(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Double {
            f.fraction(x0, y0, x1, y1) { h, s, v in (165...225).contains(h) && s > 0.08 && s < 0.6 && v > 0.55 }
        }
        let corners = [icy(0, 0, 0.1, 0.18), icy(0.9, 0, 1, 0.18), icy(0, 0.82, 0.1, 1), icy(0.9, 0.82, 1, 1)]
        let middle = icy(0.3, 0.3, 0.7, 0.7)
        return corners.min()! > 0.15 && corners.reduce(0, +) / 4 > middle + 0.15
    }

    /// Water fog reaches the lower half of the screen, or is teal at the top; an open sky is neither.
    static func isUnderwater(_ f: Frame) -> Bool {
        func wet(_ y0: Double, _ y1: Double) -> Double {
            f.fraction(0, y0, 1, y1) { h, s, v in (150...240).contains(h) && s > 0.35 && v > 0.1 }
        }
        guard wet(0, 0.5) > 0.7 else { return false }
        let teal = f.fraction(0, 0, 1, 0.5) { h, s, v in (150...198).contains(h) && s > 0.35 && v > 0.1 }
        return wet(0.5, 0.85) > 0.45 || teal > 0.6
    }
}

/// Turns frames into per-LED colours.
struct Renderer {
    var brightness = 1.0
    private var current: [Color]
    private var mouse: [Color] = [.zero, .zero]
    private var detector = GameDetector()

    private static let smoothing = 0.35
    private static let saturation = 1.7
    /// Keeps the first keys lit while the boss is still alive.
    private static let minimumBar = 0.08

    init() { current = Array(repeating: .zero, count: Layout.keys.count) }

    var state: GameDetector.State { detector.state }

    mutating func render(_ frame: Frame, now: Double, gameEffects: Bool) -> (keys: [LED: RGB], mouse: [RGB]) {
        if gameEffects { detector.update(frame, now: now) } else { detector = GameDetector() }
        let state = detector.state
        var output: [LED: RGB] = [:]
        for (i, key) in Layout.keys.enumerated() {
            let ambient = Self.ambient(frame, key.x, key.y)
            let target = Self.effect(state, x: key.x, y: key.y, seed: i, now: now) ?? ambient
            current[i] += (target - current[i]) * Self.smoothing
            output[key.led] = encode(current[i])
        }
        for zone in 0..<2 {
            // The mouse sits to the right of the keyboard, so it follows the right edge of the screen.
            let y = zone == 0 ? 0.35 : 0.75
            let ambient = Self.vivid(frame.average(0.75, y - 0.25, 1, y + 0.25))
            let target = Self.effect(state, x: 1, y: y, seed: 1000 + zone, now: now) ?? ambient
            mouse[zone] += (target - mouse[zone]) * Self.smoothing
        }
        return (output, mouse.map(encode))
    }

    private static func ambient(_ f: Frame, _ x: Double, _ y: Double) -> Color {
        vivid(f.average(x - 0.045, y - 0.1, x + 0.045, y + 0.1))
    }

    private static func vivid(_ c: Color) -> Color {
        let grey = (c.x + c.y + c.z) / 3
        return (Color(repeating: grey) + (c - Color(repeating: grey)) * saturation).clamped(lowerBound: .zero, upperBound: .one)
    }

    private static func effect(_ state: GameDetector.State, x: Double, y: Double, seed: Int, now: Double) -> Color? {
        switch state {
        case .none:
            return nil
        case .freezing:
            return noise(seed, now * 1.5) > 0.6 ? Color(0.75, 0.8, 0.9) : Color(0, 0.55, 0.7)
        case .underwater:
            let wave = 0.5 + 0.5 * sin(x * 9 + y * 4 - now * 2.2)
            return Color(0, 0.12 + 0.4 * wave, 0.45 + 0.35 * wave)
        case .boss(let health):
            // x tops out below 1 on the keyboard; only the mouse (x = 1) needs a full bar.
            return x <= max(health, minimumBar) ? Color(0.45, 0, 0.9) : .zero
        case .experience:
            let n = noise(seed, now * 5)
            return n > 0.8 ? Color(0.6, 0.8, 0.05) : n > 0.55 ? Color(0, 0.7, 0.2) : .zero
        }
    }

    /// Per-LED value noise that changes smoothly over time.
    private static func noise(_ seed: Int, _ t: Double) -> Double {
        func hash(_ n: Int) -> Double {
            var h = UInt64(truncatingIfNeeded: seed &* 73_856_093 ^ n &* 19_349_663)
            h = (h ^ h >> 30) &* 0xbf58476d1ce4e5b9
            h = (h ^ h >> 27) &* 0x94d049bb133111eb
            return Double((h ^ h >> 31) % 10_000) / 10_000
        }
        let base = Int(t.rounded(.down)), f = t - Double(base)
        return hash(base) + (hash(base + 1) - hash(base)) * f
    }

    private func encode(_ c: Color) -> RGB {
        func channel(_ v: Double) -> UInt8 { UInt8(min(255, max(0, pow(v, 1 / 1.4) * brightness * 255))) }
        return RGB(r: channel(c.x), g: channel(c.y), b: channel(c.z))
    }
}
