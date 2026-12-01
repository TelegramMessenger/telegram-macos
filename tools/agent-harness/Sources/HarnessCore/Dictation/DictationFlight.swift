import CoreGraphics
import Foundation

public enum DictationFlight {
    public static let duration = 0.42
    public static let stagger = 0.04
    public static let maximumWords = 8
    public static let bend = 0.22
    public static let landingShare = 0.92

    public static func pieces(_ text: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        var inWord = false
        for character in text {
            if character.isWhitespace {
                if inWord {
                    pieces.append(current)
                    current = ""
                    inWord = false
                }
                current.append(character)
            } else {
                inWord = true
                current.append(character)
            }
        }
        if !current.isEmpty {
            if inWord || pieces.isEmpty {
                pieces.append(current)
            } else {
                pieces[pieces.count - 1] += current
            }
        }
        return pieces
    }

    public static func words(_ text: String) -> [String] {
        pieces(text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    public static func landings(count: Int) -> [Double] {
        landings(count: count, flight: duration * landingShare)
    }

    public static func landings(count: Int, flight: Double) -> [Double] {
        (0..<min(count, maximumWords)).map { flight + stagger * Double($0) }
    }

    public static func control(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max((dx * dx + dy * dy).squareRoot(), 1)
        let normal = CGPoint(x: -dy / length, y: dx / length)
        let side: CGFloat = normal.y >= 0 ? 1 : -1
        let offset = length * bend * side
        return CGPoint(x: (start.x + end.x) / 2 + normal.x * offset, y: (start.y + end.y) / 2 + normal.y * offset)
    }

    public static func point(at t: CGFloat, from start: CGPoint, control: CGPoint, to end: CGPoint) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x, y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
    }

    public static func appKitRect(fromAccessibility rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    public static func insideField(_ caret: CGRect, field: CGRect) -> CGRect {
        guard field.height > 0, caret.minY < field.minY - 0.5, caret.minY + caret.height >= field.minY - 0.5 else {
            return caret
        }
        return caret.offsetBy(dx: 0, dy: caret.height)
    }

    public static func plausibleCaret(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.height > 2 && rect.height < 200 && !(rect.origin == .zero && rect.width == 0)
    }
}

public struct DictationFlightPath: Equatable, Sendable {
    public static let frame = 1.0 / 120.0
    public static let launchSpeed: CGFloat = 920

    public let from: CGPoint
    public let to: CGPoint
    public let intensity: CGFloat
    public let bend: CGFloat
    public let duration: Double
    public let back: CGFloat

    public init(from: CGPoint, to: CGPoint, intensity: CGFloat, index: Int, duration: Double? = nil) {
        self.from = from
        self.to = to
        let i = min(max(intensity, 0), 1)
        self.intensity = i
        let side: CGFloat = index % 2 == 0 ? -1 : 1
        bend = side * Self.lerp(0.10, 0.24, i) * Self.random(index, 0.55, 1.0)
        let distance = hypot(to.x - from.x, to.y - from.y)
        self.duration = duration ?? Self.duration(distance: distance, intensity: i)
        back = pow(22 * Self.lerp(1.6, 3.2, i) / (4 * max(distance, 60)), 1.0 / 3.0)
    }

    public static func duration(distance: CGFloat, intensity: CGFloat) -> Double {
        Double(min(max(distance / lerp(760, 2200, min(max(intensity, 0), 1)), 0.22), 0.7))
    }

    public static func intensity(dbfs: Float) -> CGFloat {
        CGFloat(min(max((dbfs + 50) / 35, 0), 1)) * 0.8 + 0.12
    }

    public static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    static func random(_ seed: Int, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let x = abs((sin(CGFloat(seed) * 78.233 + 1.7) * 43_758.545).truncatingRemainder(dividingBy: 1))
        return lerp(a, b, x)
    }

    public func ease(_ u: CGFloat) -> CGFloat {
        let x = 1 - u
        return 1 - (back + 1) * x * x * x + back * x * x
    }

    public func point(at age: Double) -> CGPoint {
        let u = CGFloat(min(max(age / duration, 0), 1))
        let s = ease(u)
        let dx = to.x - from.x
        let dy = to.y - from.y
        let control = CGPoint(x: from.x + dx * 0.5 - dy * bend, y: from.y + dy * 0.5 + dx * bend)
        let a = (1 - s) * (1 - s)
        let b = 2 * (1 - s) * s
        let c = s * s
        return CGPoint(x: a * from.x + b * control.x + c * to.x, y: a * from.y + b * control.y + c * to.y)
    }

    public func velocity(at age: Double) -> CGVector {
        if age < Self.frame * 0.5 {
            let dx = to.x - from.x
            let dy = to.y - from.y
            let d = max(hypot(dx, dy), 1e-3)
            return CGVector(dx: dx / d * Self.launchSpeed, dy: dy / d * Self.launchSpeed)
        }
        let p0 = point(at: age - Self.frame)
        let p1 = point(at: age)
        return CGVector(dx: (p1.x - p0.x) / CGFloat(Self.frame), dy: (p1.y - p0.y) / CGFloat(Self.frame))
    }

    public var heading: CGVector {
        let p0 = point(at: duration - Self.frame)
        let dx = to.x - p0.x
        let dy = to.y - p0.y
        let d = max(hypot(dx, dy), 1e-3)
        return CGVector(dx: dx / d, dy: dy / d)
    }

    public func angle(at age: Double) -> CGFloat {
        let v = velocity(at: age)
        var angle = atan2(v.dy, v.dx)
        if angle > .pi / 2 { angle -= .pi }
        if angle < -.pi / 2 { angle += .pi }
        let e = Self.smooth(0.15, 0.85, CGFloat(age / duration))
        return Self.lerp(angle * 0.22, 0, e)
    }

    public var startHeat: CGFloat {
        Self.lerp(0.08, 0.9, intensity)
    }

    public func heat(at age: Double) -> CGFloat {
        Self.lerp(startHeat, max(startHeat, 0.75), Self.smooth(0.15, 0.85, CGFloat(age / duration)))
    }

    public static func smooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    public var cooling: Double {
        Double(Self.lerp(0.24, 0.42, intensity))
    }
}

public struct DictationDust: Equatable, Sendable {
    public static let steps = 18
    public static let flashDecay = 0.09
    public static let waveLife = 0.7

    public let start: CGPoint
    public let velocity: CGVector
    public let life: Double
    public let size: CGFloat
    public let color: Int

    public func track() -> [(position: CGPoint, velocity: CGVector)] {
        var position = start
        var velocity = self.velocity
        var samples: [(CGPoint, CGVector)] = [(position, velocity)]
        let dt = CGFloat(life) / CGFloat(Self.steps)
        let substeps = 4
        for _ in 0..<Self.steps {
            for _ in 0..<substeps {
                let h = dt / CGFloat(substeps)
                let speed = hypot(velocity.dx, velocity.dy)
                let drag = exp(-(2.4 + speed * 0.011) * h)
                velocity.dx *= drag
                velocity.dy *= drag
                position.x += velocity.dx * h
                position.y += velocity.dy * h
            }
            samples.append((position, velocity))
        }
        return samples
    }

    public static func spray(from mouth: CGPoint, count: Int, seed: Int) -> [DictationDust] {
        return (0..<max(count, 0)).map { index in
            let n = seed &* 131 &+ index &* 7 &+ 3
            let angle = DictationFlightPath.random(n, 0, 2 * .pi)
            let speed = 70 + pow(DictationFlightPath.random(n + 1, 0, 1), 1.4) * 230
            return DictationDust(
                start: CGPoint(x: mouth.x + DictationFlightPath.random(n + 2, -2, 2), y: mouth.y + DictationFlightPath.random(n + 3, -2, 2)),
                velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed),
                life: Double(DictationFlightPath.random(n + 4, 0.3, 0.55)),
                size: DictationFlightPath.random(n + 5, 0.9, 1.7),
                color: index % 3
            )
        }
    }

    public static func bang(centre: CGPoint, width: CGFloat, count: Int, seed: Int) -> [DictationDust] {
        let reach = min(max(width / 90, 0.22), 0.42)
        return (0..<count).map { index in
            let n = seed * 131 + index * 7
            let angle = DictationFlightPath.random(n, 0, 2 * .pi)
            let speed = (140 + pow(DictationFlightPath.random(n + 1, 0, 1), 1.6) * 1100) * reach
            let along = DictationFlightPath.random(n + 2, -0.35, 0.35) * width
            return DictationDust(
                start: CGPoint(x: centre.x + along, y: centre.y + DictationFlightPath.random(n + 3, -1.5, 1.5)),
                velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed * 0.42),
                life: Double(DictationFlightPath.random(n + 4, 0.4, 0.9)),
                size: DictationFlightPath.random(n + 5, 0.35, 0.85),
                color: index % 3
            )
        }
    }

    public static func alpha(at t: Double, life: Double) -> CGFloat {
        let u = CGFloat(min(max(t / life, 0), 1))
        return max(0, 1 - u * u)
    }

    public static func stretch(_ velocity: CGVector) -> CGFloat {
        min(3.2, 1 + hypot(velocity.dx, velocity.dy) / 220)
    }

    public static func flash(at t: Double) -> CGFloat {
        CGFloat(exp(-t / flashDecay))
    }

    public static func flashRadius(at t: Double, width: CGFloat) -> CGFloat {
        6 + CGFloat(pow(max(t, 0) / 0.3, 0.4)) * (width * 0.3 + 14)
    }

    public static func ring(count: Int, seed: Int) -> [(angle: CGFloat, size: CGFloat, lag: CGFloat)] {
        (0..<count).map { index in
            let n = seed * 71 + index * 13
            let angle = (CGFloat(index) + DictationFlightPath.random(n, -0.35, 0.35)) / CGFloat(count) * 2 * .pi
            return (angle, DictationFlightPath.random(n + 1, 0.3, 0.7), DictationFlightPath.random(n + 2, 0.9, 1.08))
        }
    }

    public static func ringPoint(centre: CGPoint, angle: CGFloat, lag: CGFloat, at t: Double, width: CGFloat) -> CGPoint {
        let radius = wave(at: t, width: width).radius * lag
        return CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius * 0.4)
    }

    public static func wave(at t: Double, width: CGFloat) -> (radius: CGFloat, alpha: CGFloat, line: CGFloat) {
        let w = min(max(t / waveLife, 0), 1)
        let fade = CGFloat(pow(1 - w, 1.6))
        return (4 + (width * 0.6 + 40) * CGFloat(pow(w, 0.4)), 0.6 * fade, 0.6 + 2.2 * fade)
    }
}

public struct DictationFlightText: Equatable, Sendable {
    public let word: String
    public let leadingSpaces: Int

    public init(piece: String) {
        leadingSpaces = piece.prefix(while: { $0 == " " || $0 == "\t" }).count
        word = piece.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func start(caret: CGPoint, inFlight: (x: CGFloat, y: CGFloat, until: Double)?, now: Double) -> CGPoint {
        guard let inFlight, now < inFlight.until else {
            return caret
        }
        return CGPoint(x: inFlight.x, y: inFlight.y)
    }

    public static func lineCentre(caret: CGFloat, line: Int, lineHeight: CGFloat, fieldBottom: CGFloat?) -> CGFloat {
        guard line > 0 else {
            return caret
        }
        guard let fieldBottom else {
            return caret - CGFloat(line) * lineHeight
        }
        let room = max(0, Int(floor((caret - lineHeight / 2 - fieldBottom + 1) / lineHeight)))
        return caret - CGFloat(min(line, room)) * lineHeight
    }

    public static func landings(_ pieces: [DictationFlightText], caret: CGFloat, width: (String) -> CGFloat, space: CGFloat) -> [(start: CGFloat, width: CGFloat)] {
        landings(pieces, caret: caret, line: 0, lineStart: nil, right: nil, width: width, space: space).map { ($0.start, $0.width) }
    }

    public static func landings(_ pieces: [DictationFlightText], caret: CGFloat, line: Int, lineStart: CGFloat?, right: CGFloat?, width: (String) -> CGFloat, space: CGFloat) -> [(start: CGFloat, width: CGFloat, line: Int)] {
        var x = caret
        var line = line
        return pieces.map { piece in
            let w = width(piece.word)
            let spaced = x + CGFloat(piece.leadingSpaces) * space
            if let right, let lineStart, spaced + w > right, x > lineStart + 0.5 {
                line += 1
                x = lineStart
            } else {
                x = spaced
            }
            defer { x += w }
            return (x, w, line)
        }
    }
}

public enum DictationFlightTint {
    public static let stops: [(CGFloat, CGFloat, CGFloat)] = [(0.36, 0.60, 0.98), (0.56, 0.74, 1.0), (0.78, 0.88, 1.0), (0.96, 0.98, 1.0)]

    public static func tone(_ heat: CGFloat) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let scaled = min(max(heat, 0), 1) * 3
        let index = min(Int(scaled), 2)
        let t = scaled - CGFloat(index)
        let a = stops[index]
        let b = stops[index + 1]
        return (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }

    public static func tone(_ heat: CGFloat, base: DictationRGB) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let mix: (CGFloat, CGFloat) -> (CGFloat, CGFloat, CGFloat) = { scale, white in
            (min(1, base.red * scale + (1 - base.red * scale) * white), min(1, base.green * scale + (1 - base.green * scale) * white), min(1, base.blue * scale + (1 - base.blue * scale) * white))
        }
        let stops = [mix(0.8, 0), mix(1, 0), mix(1, 0.5), mix(1, 0.9)]
        let scaled = min(max(heat, 0), 1) * 3
        let index = min(Int(scaled), 2)
        let t = scaled - CGFloat(index)
        let a = stops[index]
        let b = stops[index + 1]
        return (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }
}
