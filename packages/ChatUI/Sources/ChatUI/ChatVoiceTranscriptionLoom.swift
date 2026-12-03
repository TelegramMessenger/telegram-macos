import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI

protocol ChatVoiceTranscriptionAura: AnyObject {
    func setListening(_ listening: Bool, animated: Bool)
    func updateLevel(_ level: CGFloat)
}

extension ChatVoiceTranscriptionView: ChatVoiceTranscriptionAura {}

enum ChatAuraSVG {
    static func string(_ path: CGPath, offset: CGPoint = .zero) -> String {
        var result = ""
        result.reserveCapacity(4096)
        func n(_ value: CGFloat) -> String {
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(Double(rounded))
        }
        func p(_ point: CGPoint) -> String {
            n(point.x + offset.x) + " " + n(point.y + offset.y)
        }
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                result += "M" + p(points[0])
            case .addLineToPoint:
                result += "L" + p(points[0])
            case .addQuadCurveToPoint:
                result += "Q" + p(points[0]) + " " + p(points[1])
            case .addCurveToPoint:
                result += "C" + p(points[0]) + " " + p(points[1]) + " " + p(points[2])
            case .closeSubpath:
                result += "Z"
            @unknown default:
                break
            }
        }
        return result
    }
}

final class ChatVoiceTranscriptionAuraModel: ChatVoiceTranscriptionAura {
    static let loopDuration: Double = 18
    static let loopFrames = 60
    static let loopPoints = 96
    static let loopRates: (CGFloat, CGFloat, CGFloat) = (2 * .pi * 5 / 18, 2 * .pi * 3 / 18, 2 * .pi * 2 / 18)
    static let pulseFrames = 16
    private static let glowWidths: [CGFloat] = [20, 13, 8, 4]
    private static let glowExpansion: [CGFloat] = [6, 5, 3, 1]
    private static let glowOpacity: [CGFloat] = [0.05, 0.09, 0.18, 0.32]
    private static let glowBlur: [CGFloat] = [3, 1.5, 0, 0]

    private let context: any AccountContextProtocol
    private var size: NSSize = .zero
    private var listening = false
    private var opacityDuration: Double = 0
    private var targetLevel: CGFloat = 0
    private var audioLevel: CGFloat = 0
    private var pushedLevel: CGFloat = -1
    private var animationTime: Double = 0
    private var emissionClock: CGFloat = 0.36
    private var pulses: [(id: Int, pulse: ChatDictationAuraPulse, record: Value)] = []
    private var nextPulse = 0
    private var animator: ConstantDisplayLinkAnimator?
    private var filamentCache: [String: Value] = [:]
    private var last: Value = .null
    var push: ((Value) -> Void)?

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    deinit {
        animator?.invalidate()
    }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || context.isLite(.animations)
    }

    private var reduceBlur: Bool {
        context.isLite(.blur) || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    func setListening(_ listening: Bool, animated: Bool) {
        self.listening = listening
        opacityDuration = animated && !reduceMotion ? 0.22 : 0
        if !listening {
            targetLevel = 0
            audioLevel = 0
            pulses.removeAll()
            emissionClock = 0.36
        }
        updateAnimator()
        render(force: true)
    }

    func updateLevel(_ level: CGFloat) {
        guard listening else { return }
        targetLevel = pow(max(0, min(1, level.isFinite ? level : 0)), 0.65)
        if animator?.isPaused != false {
            audioLevel = targetLevel
            render(force: false)
        }
    }

    func updateLayout(size: NSSize) {
        guard size != self.size else { return }
        self.size = size
        filamentCache = [:]
        render(force: true)
    }

    func hide(completion: @escaping () -> Void) {
        let animated = !reduceMotion
        listening = false
        pulses.removeAll()
        opacityDuration = animated ? 0.22 : 0
        updateAnimator()
        render(force: true)
        if animated {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: completion)
        } else {
            completion()
        }
    }

    private func updateAnimator() {
        let running = listening && !reduceMotion
        if running, animator == nil {
            animator = ConstantDisplayLinkAnimator(framesPerSecond: .fps(30), update: { [weak self] duration in
                self?.advance(by: duration)
            })
        }
        animator?.isPaused = !running
    }

    private func advance(by duration: CGFloat) {
        guard listening, !reduceMotion else {
            updateAnimator()
            return
        }
        let delta = max(0, min(0.05, duration))
        animationTime += Double(delta)
        let rate: CGFloat = targetLevel > audioLevel ? 22 : 8
        audioLevel += (targetLevel - audioLevel) * (1 - exp(-delta * rate))
        let before = pulses.count
        pulses.removeAll(where: { animationTime - $0.pulse.born >= ChatDictationAuraPulse.lifetime })
        var changed = pulses.count != before
        emissionClock += delta
        if targetLevel > 0.12, audioLevel > 0.18, emissionClock >= 0.36 {
            emissionClock = 0
            if pulses.count == 4 {
                pulses.removeFirst()
            }
            let pulse = ChatDictationAuraPulse(born: animationTime, energy: audioLevel)
            nextPulse += 1
            pulses.append((nextPulse, pulse, pulseRecord(id: nextPulse, pulse: pulse)))
            changed = true
        }
        render(force: changed)
    }

    private var field: CGRect {
        let padding = ChatDictationAura.padding
        return CGRect(x: padding, y: padding, width: size.width, height: size.height)
    }

    private func pulseRecord(id: Int, pulse: ChatDictationAuraPulse) -> Value {
        let field = self.field
        var paths: [Value] = []
        var opacities: [Value] = []
        var widths: [Value] = []
        var times: [Value] = []
        for frame in 0 ... Self.pulseFrames {
            let progress = Double(frame) / Double(Self.pulseFrames)
            let time = pulse.born + progress * ChatDictationAuraPulse.lifetime
            let p = pulse.progress(at: time)
            widths.append(.double(Double(1.5 + (1 - p) * 1.5)))
            paths.append(.string(ChatAuraSVG.string(ChatDictationAura.path(around: field, level: pulse.energy * (1 - p) * 0.35, time: time, band: pulse.energy * 0.8, motion: true, expansion: pulse.expansion(at: time), points: Self.loopPoints))))
            opacities.append(.double(Double(pulse.opacity(at: time)) * 0.65))
            times.append(.double(progress))
        }
        return .record(LoomRecord([
            "id": .int(id),
            "paths": .list(paths),
            "ops": .list(opacities),
            "times": .list(times),
            "d": .double(ChatDictationAuraPulse.lifetime),
            "w": .double(3),
            "lws": .list(widths),
            "blur": .double(reduceBlur ? 0 : 0.8),
        ]))
    }

    private func filament(bucket: CGFloat) -> Value {
        let key = "\(bucket)"
        if let cached = filamentCache[key] {
            return cached
        }
        let field = self.field
        let paths: [Value]
        if reduceMotion {
            paths = [.string(ChatAuraSVG.string(ChatDictationAura.path(around: field, level: bucket, time: 0, band: 1, motion: false, points: Self.loopPoints)))]
        } else {
            paths = (0 ... Self.loopFrames).map { frame in
                let time = Self.loopDuration * Double(frame) / Double(Self.loopFrames)
                return .string(ChatAuraSVG.string(ChatDictationAura.path(around: field, level: bucket, time: time, band: 1, motion: true, rates: Self.loopRates, points: Self.loopPoints)))
            }
        }
        let value: Value = .list(paths)
        filamentCache[key] = value
        return value
    }

    private func render(force: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        let level = (audioLevel * 20).rounded() / 20
        guard force || level != pushedLevel else { return }
        pushedLevel = level
        let padding = ChatDictationAura.padding
        let bounds = CGRect(x: 0, y: 0, width: size.width + padding * 2, height: size.height + padding * 2)
        let field = self.field
        let radius = min(20, min(field.width, field.height) / 2)
        let fieldPath = CGPath(roundedRect: field, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let exterior = CGMutablePath()
        exterior.addRect(bounds)
        if radius > 0 {
            exterior.addRoundedRect(in: field, cornerWidth: radius, cornerHeight: radius)
        }
        let colors: [Value] = ChatDictationAura.colors(accent: theme.colors.accent, isDark: theme.colors.isDark).map { .string(ChatInputAccessoryLoomContent.color($0)) }
        let glows: [Value] = Self.glowWidths.indices.map { index in
            .record(LoomRecord([
                "i": .int(index),
                "w": .double(Double(Self.glowWidths[index] + level * Self.glowExpansion[index])),
                "o": .double(Double(Self.glowOpacity[index] * (0.7 + level * 0.7))),
                "blur": .double(Double(Self.glowBlur[index])),
            ]))
        }
        let bucket = (level * 4).rounded() / 4
        let diagonal = ceil(sqrt(bounds.width * bounds.width + bounds.height * bounds.height))
        let value: Value = .record(LoomRecord([
            "on": .bool(true),
            "o": .double(listening ? 1 : 0),
            "od": .double(opacityDuration),
            "pad": .double(Double(padding)),
            "w": .double(Double(bounds.width)),
            "h": .double(Double(bounds.height)),
            "side": .double(Double(diagonal)),
            "sx": .double(Double((bounds.width - diagonal) / 2)),
            "sy": .double(Double((bounds.height - diagonal) / 2)),
            "colors": .list(colors),
            "cflow": .list(ChatVoiceTranscriptionLoom.colorFlow(colors)),
            "locs": .list((0 ..< colors.count).map { .double(Double($0) / Double(max(1, colors.count - 1))) }),
            "flow": .bool(listening && !reduceMotion),
            "field": .string(ChatAuraSVG.string(fieldPath)),
            "exterior": .string(ChatAuraSVG.string(exterior)),
            "glowsOn": .bool(!reduceBlur),
            "glows": .list(glows),
            "ribbon": .double(Double(1.8 + level * 0.5)),
            "fo": .double(Double(0.12 + level * 0.08)),
            "fpaths": filament(bucket: bucket),
            "fd": .double(Self.loopDuration),
            "fr": .int(Int(bucket * 4)),
            "pulses": .list(reduceMotion ? [] : pulses.map(\.record)),
        ]))
        guard value != last else { return }
        last = value
        push?(value)
    }
}

final class ChatVoiceTranscriptionLoom {
    let screen: ChatInputPartScreen
    let aura: ChatVoiceTranscriptionView?
    let model: ChatVoiceTranscriptionAuraModel?
    private var last: Value = .null

    var view: NSView {
        screen.view
    }

    init?(context: any AccountContextProtocol, aura: ChatVoiceTranscriptionView) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.aura = aura
        self.model = nil
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.transcription", bundle: .module), environment: environment, account: nil, frame: .zero, state: [:], media: { [weak aura] element, _ in
            guard element.style.image == "transcription:aura", let aura else { return nil }
            return ChatInputRecordingHostedView(aura)
        }), screen.part != nil else { return nil }
        self.screen = screen
        screen.role = "transcription"
    }

    init?(engineContext context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let model = ChatVoiceTranscriptionAuraModel(context: context)
        self.aura = nil
        self.model = model
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.transcription.aura", bundle: .module), environment: environment, account: nil, frame: .zero, state: [:]), screen.part != nil else { return nil }
        self.screen = screen
        screen.role = "transcription"
        model.push = { [weak screen] value in
            _ = screen?.handle("update", [value], timing: .coalesced)
        }
    }

    func updateLayout(frame: NSRect, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: screen.view, frame: frame)
        if let model {
            model.updateLayout(size: frame.size)
            return
        }
        aura?.updateLayout(size: frame.size, transition: transition)
        let value: Value = .record(LoomRecord([
            "on": .bool(true),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }

    func show(in inputView: ChatInputView) {
        if let document = inputView.document {
            screen.attach(to: document, role: "transcription")
        } else {
            inputView.addSubview(screen.view)
        }
    }

    func hide(animated: Bool) {
        let remove: () -> Void = {
            _ = self.screen.handle("update", [.record(LoomRecord(["on": .bool(false), "w": .double(0), "h": .double(0)]))])
            if self.screen.isAttached {
                self.screen.detach()
            } else {
                self.screen.view.removeFromSuperview()
            }
        }
        if let model {
            if animated {
                model.hide(completion: remove)
            } else {
                remove()
            }
        } else if animated, let aura {
            aura.animateOut(completion: remove)
        } else {
            remove()
        }
    }
}

extension ChatControllerView {
    var hasInputDocument: Bool {
        inputView.document != nil
    }

    func showTranscriptionLoom(_ view: ChatVoiceTranscriptionView, context: any AccountContextProtocol) -> Bool {
        guard let loom = ChatVoiceTranscriptionLoom(context: context, aura: view) else { return false }
        transcriptionLoom = loom
        loom.show(in: inputView)
        layoutTranscriptionLoom(transition: .immediate)
        return true
    }

    func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionAura? {
        guard inputView.document != nil, let loom = ChatVoiceTranscriptionLoom(engineContext: context), let model = loom.model else { return nil }
        hideTranscriptionView(animated: false)
        inputView.setTranscribing(true)
        transcriptionLoom = loom
        loom.show(in: inputView)
        layoutTranscriptionLoom(transition: .immediate)
        return model
    }

    func layoutTranscriptionLoom(transition: ContainedViewLayoutTransition) {
        layoutDictationEnhanceLoom(transition: transition)
        guard let loom = transcriptionLoom else { return }
        loom.updateLayout(frame: inputView.transcriptionFrame(in: loom.view.superview ?? inputView), transition: transition)
    }
}

extension ChatVoiceTranscriptionLoom {
    static func colorFlow(_ colors: [Value]) -> [Value] {
        guard colors.count > 1 else { return [.list(colors), .list(colors)] }
        let count = colors.count - 1
        return (0 ... count).map { offset in
            let shifted = (0 ..< count).map { colors[($0 + offset) % count] }
            return .list(shifted + [shifted[0]])
        }
    }
}
