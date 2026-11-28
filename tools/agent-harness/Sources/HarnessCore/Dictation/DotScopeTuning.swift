import Foundation

public enum DotScopeProcessing: String, Codable, CaseIterable, Equatable {
    case sweep
    case flow
    case pulse

    public var label: String {
        switch self {
        case .sweep: return "Sweep"
        case .flow: return "Flow"
        case .pulse: return "Pulse"
        }
    }
}

public enum DotScopePlacement: String, Codable, CaseIterable, Equatable {
    case below
    case menuBar = "menu-bar"
    case notch

    public var label: String {
        switch self {
        case .below: return "Below the menu bar"
        case .menuBar: return "In the menu bar"
        case .notch: return "From the notch"
        }
    }
}

public struct DotScopeTuning: Codable, Equatable {
    public static let maxColumns = 96
    public static let maxRows = 15
    public static let maxDots = 1024
    public static let plateHeight: Float = 26

    public var columns: Float = 43
    public var rows: Float = 9
    public var spacing: Float = 2.6
    public var width: Float = 112
    public var processingWidth: Float = 76
    public var height: Float = DotScopeTuning.plateHeight
    public var braidSpeed: Float = 1
    public var helixCycles: Float = 1.6
    public var gain: Float = 1
    public var response: Float = 6.5
    public var release: Float = 0.15
    public var historySpeed: Float = 150
    public var phosphor: Float = 0.6
    public var glow: Float = 1
    public var saturation: Float = 1
    public var shimmerPass: Float = 0.55
    public var shimmer: Float = 1
    public var transition: Float = 0.3
    public var bounce: Float = 0.15
    public var autoLevel = true
    public var autoRelease: Float = 3
    public var noiseFloor: Float = -60
    public var processing: DotScopeProcessing = .flow
    public var placement: DotScopePlacement = .below
    public var pretendNotch = false
    public var islandSpread: Float = 28

    public init() {}

    enum CodingKeys: String, CodingKey {
        case columns, rows, spacing, width
        case processingWidth = "processing_width"
        case height
        case braidSpeed = "braid_speed"
        case helixCycles = "helix_cycles"
        case gain, response, release
        case historySpeed = "history_speed"
        case phosphor, glow, saturation
        case shimmerPass = "shimmer_pass"
        case shimmer, transition, bounce
        case autoLevel = "auto_level"
        case autoRelease = "auto_release"
        case noiseFloor = "noise_floor"
        case processing, placement
        case pretendNotch = "pretend_notch"
        case islandSpread = "island_spread"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DotScopeTuning()
        func f(_ key: CodingKeys, _ fallback: Float) -> Float {
            (try? c.decodeIfPresent(Float.self, forKey: key)) ?? fallback
        }
        columns = f(.columns, d.columns)
        rows = f(.rows, d.rows)
        spacing = f(.spacing, d.spacing)
        width = f(.width, d.width)
        processingWidth = f(.processingWidth, d.processingWidth)
        height = f(.height, d.height)
        braidSpeed = f(.braidSpeed, d.braidSpeed)
        helixCycles = f(.helixCycles, d.helixCycles)
        gain = f(.gain, d.gain)
        response = f(.response, d.response)
        release = f(.release, d.release)
        historySpeed = f(.historySpeed, d.historySpeed)
        phosphor = f(.phosphor, d.phosphor)
        glow = f(.glow, d.glow)
        saturation = f(.saturation, d.saturation)
        shimmerPass = f(.shimmerPass, d.shimmerPass)
        shimmer = f(.shimmer, d.shimmer)
        transition = f(.transition, d.transition)
        bounce = f(.bounce, d.bounce)
        autoLevel = (try? c.decodeIfPresent(Bool.self, forKey: .autoLevel)) ?? d.autoLevel
        autoRelease = f(.autoRelease, d.autoRelease)
        noiseFloor = f(.noiseFloor, d.noiseFloor)
        processing = (try? c.decodeIfPresent(DotScopeProcessing.self, forKey: .processing)) ?? d.processing
        placement = (try? c.decodeIfPresent(DotScopePlacement.self, forKey: .placement)) ?? d.placement
        pretendNotch = (try? c.decodeIfPresent(Bool.self, forKey: .pretendNotch)) ?? d.pretendNotch
        islandSpread = f(.islandSpread, d.islandSpread)
    }

    public func clamped() -> DotScopeTuning {
        var copy = self
        let defaults = DotScopeTuning()
        for knob in DotScopeKnob.all {
            let value = knob.get(copy)
            knob.set(&copy, value.isFinite ? value : knob.get(defaults))
        }
        let rows = min(Self.maxDots / Int(copy.columns), Self.maxRows)
        copy.rows = min(copy.rows, Float(rows))
        return copy
    }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ data: Data) -> DotScopeTuning? {
        (try? JSONDecoder().decode(DotScopeTuning.self, from: data))?.clamped()
    }

    public static func load(from url: URL) -> DotScopeTuning {
        guard let data = try? Data(contentsOf: url), let tuning = decode(data) else {
            return DotScopeTuning()
        }
        return tuning
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((json + "\n").utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public struct DotScopeKnob {
    public let key: String
    public let label: String
    public let min: Float
    public let max: Float
    public let whole: Bool
    public let unit: String
    let path: WritableKeyPath<DotScopeTuning, Float>

    init(_ path: WritableKeyPath<DotScopeTuning, Float>, _ key: String, _ label: String, _ min: Float, _ max: Float, _ unit: String = "", whole: Bool = false) {
        self.path = path
        self.key = key
        self.label = label
        self.min = min
        self.max = max
        self.unit = unit
        self.whole = whole
    }

    public static let all: [DotScopeKnob] = [
        DotScopeKnob(\.columns, "dot-columns", "Columns", 11, Float(DotScopeTuning.maxColumns), whole: true),
        DotScopeKnob(\.rows, "dot-rows", "Rows", 3, Float(DotScopeTuning.maxRows), whole: true),
        DotScopeKnob(\.spacing, "dot-spacing", "Dot spacing", 1.6, 4, " pt"),
        DotScopeKnob(\.width, "dot-width", "Recording width", 40, 280, " pt"),
        DotScopeKnob(\.processingWidth, "dot-processing-width", "Processing width", 26, 280, " pt"),
        DotScopeKnob(\.height, "dot-height", "Height", 14, 40, " pt"),
        DotScopeKnob(\.braidSpeed, "dot-braid-speed", "Braid speed", 0, 3, "x"),
        DotScopeKnob(\.helixCycles, "dot-helix", "Helix turns", 0, 4),
        DotScopeKnob(\.gain, "dot-gain", "Input gain", 0.25, 3, "x"),
        DotScopeKnob(\.response, "dot-response", "Amplitude response", 1, 16, " Hz"),
        DotScopeKnob(\.release, "dot-release", "Smoothing", 0.03, 0.6, " s"),
        DotScopeKnob(\.historySpeed, "dot-history", "History speed", 40, 400, " pt/s"),
        DotScopeKnob(\.phosphor, "dot-phosphor", "Phosphor tail", 0.05, 1.5, " s"),
        DotScopeKnob(\.glow, "dot-glow", "Glow", 0, 3, "x"),
        DotScopeKnob(\.saturation, "dot-saturation", "Colour", 0, 2.5, "x"),
        DotScopeKnob(\.shimmerPass, "dot-shimmer-pass", "Shimmer pass", 0.2, 1.5, " s"),
        DotScopeKnob(\.shimmer, "dot-shimmer", "Shimmer brightness", 0, 2.5, "x"),
        DotScopeKnob(\.transition, "dot-transition", "Transition", 0.1, 0.8, " s"),
        DotScopeKnob(\.bounce, "dot-bounce", "Bounce", 0, 0.6),
        DotScopeKnob(\.autoRelease, "dot-auto-release", "Auto-level release", 0.5, 10, " s"),
        DotScopeKnob(\.noiseFloor, "dot-noise-floor", "Noise floor", -80, -30, " dB"),
        DotScopeKnob(\.islandSpread, "dot-island-spread", "Island past the notch", 0, 60, " pt")
    ]

    public func get(_ tuning: DotScopeTuning) -> Float {
        tuning[keyPath: path]
    }

    public func set(_ tuning: inout DotScopeTuning, _ value: Float) {
        let value = Swift.min(Swift.max(value, min), max)
        tuning[keyPath: path] = whole ? value.rounded(.toNearestOrAwayFromZero) : value
    }

    public func fraction(_ tuning: DotScopeTuning) -> Float {
        Swift.min(Swift.max((get(tuning) - min) / (max - min), 0), 1)
    }

    public func setFraction(_ tuning: inout DotScopeTuning, _ fraction: Float) {
        set(&tuning, min + Swift.min(Swift.max(fraction, 0), 1) * (max - min))
    }

    public func display(_ tuning: DotScopeTuning) -> String {
        let value = get(tuning)
        if whole {
            return String(format: "%.0f", value)
        }
        if max - min >= 40 {
            return String(format: "%.0f", value) + unit
        }
        return String(format: "%.2f", value) + unit
    }
}

public enum DotScopeLevel {
    public static let silent: Float = -120

    public static func loudness(rms: Float) -> Float {
        20 * log10(max(rms, 0) + 1e-6)
    }

    public static func fixed(_ loudness: Float) -> Float {
        min(max((loudness + 40) / 30, 0), 1)
    }

    public static func demoLevel(_ time: Float) -> Float {
        let phraseLength: Float = 2.4
        let spoken: Float = 1.7
        let phrase = (time / phraseLength).rounded(.down)
        let t = time - phrase * phraseLength
        if t > spoken {
            return 0.04
        }
        let shape = pow(sin(Float.pi * t / spoken), 0.4)
        let rate = 2 * Float.pi * (4.3 + 0.6 * sin(phrase * 1.7))
        let syllable = 0.5 + 0.5 * sin(rate * t + phrase)
        let stress = 0.75 + 0.25 * sin(2 * Float.pi * 1.1 * t + 2 * phrase)
        return min(max(0.08 + 0.82 * shape * pow(syllable, 1.6) * stress, 0), 1)
    }

    public static func demoLoudness(_ time: Float) -> Float {
        -58 + 28 * demoLevel(time)
    }
}
