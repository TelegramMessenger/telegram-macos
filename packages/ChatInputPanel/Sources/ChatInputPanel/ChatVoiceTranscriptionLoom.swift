import QuartzCore
import LoomAppKit
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI

enum ChatDictationSVG {
    static func string(_ path: CGPath, box: CGSize? = nil) -> String {
        var result = box == nil ? "" : "M0 0 L0 0"
        result.reserveCapacity(4096)
        func n(_ value: CGFloat) -> String {
            if box != nil { return String(format: "%.2f", Double(value)) }
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(Double(rounded))
        }
        func p(_ point: CGPoint) -> String { n(point.x) + " " + n(point.y) }
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: result += "M" + p(points[0])
            case .addLineToPoint: result += "L" + p(points[0])
            case .addQuadCurveToPoint: result += "Q" + p(points[0]) + " " + p(points[1])
            case .addCurveToPoint: result += "C" + p(points[0]) + " " + p(points[1]) + " " + p(points[2])
            case .closeSubpath: result += "Z"
            @unknown default:
                break
            }
        }
        if let box { result += "M" + n(box.width) + " " + n(box.height) }
        return result
    }
}

public final class ChatVoiceTranscriptionLoom {
    public let screen: ChatInputPartScreen
    static let loopDuration: Double = 18, loopFrames = 60
    static let loopPoints = 96
    static let loopRates: (CGFloat, CGFloat, CGFloat) = (2 * .pi * 5 / 18, 2 * .pi * 3 / 18, 2 * .pi * 2 / 18)
    private let context: any AccountContextProtocol
    private var size: NSSize = .zero
    private var state: LoomRecord = [:]
    private var pulses: [(end: Double, record: Value)] = []
    private var animator: LoomFrameLink?
    private var filamentCache: [CGFloat: Value] = [:]
    private var last: Value = .null
    public init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = ChatInputPartScreen(.bundled(id: "chat.input.transcription.aura", bundle: ChatInputPanelBundle.bundle),
                  environment: environment, frame: .zero), screen.canAttach else { return nil }
        self.context = context
        self.screen = screen
        screen.role = "transcription"
    }

    deinit { animator?.invalidate() }

    public func show(in document: ChatInputDocumentHost) { screen.attach(to: document, role: "transcription") }

    private var reduceMotion: Bool { Platform.current.accessibility.reduceMotion || context.isLite(.animations) }

    private var reduceBlur: Bool { context.isLite(.blur) || Platform.current.accessibility.reduceTransparency }

    func setListening(_ listening: Bool, animated: Bool) { update(listening ? "listen" : "stop", animated: animated) }

    func updateLevel(_ level: CGFloat) {
        guard state["listening"] == .bool(true) else { return }
        update("level", level.isFinite ? level : 0)
    }

    public func updateLayout(frame: NSRect, transition: ContainedViewLayoutTransition) {
        screen.updateStandaloneFrame(frame, transition: transition)
        guard size != frame.size else { return }
        size = frame.size
        filamentCache.removeAll()
        update("layout")
    }

    public func hide(animated: Bool) {
        let remove = {
            self.screen.handle("update", [["on": false, "w": 0, "h": 0]])
            self.screen.detach()
        }
        guard animated else { return remove() }
        update("hide", animated: true)
        let duration = state["od"]?.asDouble ?? 0
        guard duration > 0 else { return remove() }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: remove)
    }

    private func update(_ event: String, _ value: CGFloat = 0, animated: Bool = false) {
        let previous = state
        let plan = ChatInputRootPlanner.shared.resolve("auraStep", [
            .record(state), .string(event), loomD(value), .bool(animated), .bool(reduceMotion), .bool(reduceBlur)
        ], document: screen.documentHost, cache: false)
        guard case let .record(next)? = plan["state"] else { return }
        state = next
        let running = next["flow"] == .bool(true)
        if running, animator == nil {
            animator = LoomScreenFrames.shared.link(maxFps: 30, paused: true, { [weak self] dt in self?.update("tick", dt) })
        }
        animator?.isPaused = !running
        let time = next["time"]?.asDouble ?? 0
        let count = pulses.count
        pulses.removeAll { !running || time >= $0.end }
        if case let .record(pulse)? = plan["pulse"] { emitPulse(pulse, at: time) }
        if plan["force"] == .bool(true) || previous["level"] != next["level"] || count != pulses.count { render() }
    }

    private var field: CGRect {
        let padding = ChatDictationAura.padding
        return CGRect(x: padding, y: padding, width: size.width, height: size.height)
    }

    private func emitPulse(_ plan: LoomRecord, at animationTime: Double) {
        guard let frames = plan["frames"]?.asList, let duration = plan["duration"]?.asDouble,
              case let .record(pulse)? = plan["pulse"] else { return }
        let paths: [Value] = frames.compactMap { frame in
            guard case let .record(v) = frame, let level = v["level"]?.asDouble, let time = v["time"]?.asDouble,
                  let band = v["band"]?.asDouble, let expansion = v["expansion"]?.asDouble else { return nil }
            let path = ChatDictationAura.path(around: field, level: level, time: time, band: band, motion: true, expansion: expansion, points: Self.loopPoints)
            return .string(ChatDictationSVG.string(path))
        }
        guard paths.count == frames.count, !paths.isEmpty else { return }
        if pulses.count == 4 { pulses.removeFirst() }
        pulses.append((animationTime + duration, .record(pulse.merging(["paths": .list(paths)]))))
    }

    private func filament(bucket: CGFloat) -> Value {
        let motion = !reduceMotion
        let key: CGFloat = motion ? bucket : -1
        if let cached = filamentCache[key] { return cached }
        let paths: Value = .list((0 ... (motion ? Self.loopFrames : 0)).map { frame in
            let time = Self.loopDuration * Double(frame) / Double(Self.loopFrames)
            let path = ChatDictationAura.path(around: field, level: bucket, time: time, band: 1, motion: motion, rates: Self.loopRates, points: Self.loopPoints)
            return .string(ChatDictationSVG.string(path))
        })
        filamentCache[key] = paths
        return paths
    }

    private func render() {
        guard size.width > 0, size.height > 0 else { return }
        let padding = ChatDictationAura.padding
        let bounds = CGRect(x: 0, y: 0, width: size.width + padding * 2, height: size.height + padding * 2)
        let field = self.field
        let radius = min(20, min(field.width, field.height) / 2)
        let fieldPath = CGPath(roundedRect: field, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let exterior = CGMutablePath()
        exterior.addRect(bounds)
        if radius > 0 { exterior.addRoundedRect(in: field, cornerWidth: radius, cornerHeight: radius) }
        let colors: [Value] = ChatDictationAura.colors(accent: theme.colors.accent, isDark: theme.colors.isDark).map { .string(ChatInputAccessoryLoomContent.color($0)) }
        let bucket = state["fr"]?.asDouble ?? 0
        let value = Value.record(state.merging([
            "pad": loomD(padding), "w": loomD(bounds.width), "h": loomD(bounds.height),
            "colors": .list(colors),
            "field": .string(ChatDictationSVG.string(fieldPath)), "exterior": .string(ChatDictationSVG.string(exterior)),
            "fpaths": filament(bucket: bucket / 4), "fd": .double(Self.loopDuration), "pulses": .list(pulses.map(\.record))
        ]))
        guard value != last else { return }
        last = value
        screen.handle("update", [value], timing: .coalesced)
    }
}
