import InputDataUI
import ChatCore
import Cocoa
import LoomAppKit
import TelegramTheme
import LoomCore
import LoomUI

public final class ChatInputSendProvider {
    typealias Part = ChatInputSendClusterLoomHost.Part

    let cluster: ChatInputSendClusterLoomHost
    let chatInteraction: ChatInteraction
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme { chatInputResolvedTheme(chatTheme) }
    private var state: LoomRecord = ["kind": "voice", "enabled": true, "editing": false, "loading": false]
    private var editing: Bool { state["editing"] == .bool(true) }
    private var enabled: Bool { state["enabled"] == .bool(true) }
    private(set) var active: Part = .voice
    private(set) var isInField = false
    private(set) var desiredSize = ChatInputSendModel.buttonSize
    private var first = true
    private(set) var isDictating = false
    private var aiRewriteAvailable = false, aiRewriteInProgress = false
    private var aiRewriteIconHidden = false
    private var waveform: Value = .null
    private var waveFades = false
    private var waveReveal: LoomRecord?
    private var bubble: Value = .null
    private var bubbleTicker: LoomFrameLink?
    private var finishesDictation = false
    private var dictationIconWork: DispatchWorkItem?
    private var hideWork: [Part: DispatchWorkItem] = [:]
    let glassDrag = ChatInputGlassDrag()
    var glassDragPart: Part = .voice
    var suppressDrag = false
    private var rootGlassPress: ((CATransform3D?, LoomGlassPressMotion) -> Void)?

    var screen: ChatInputPartScreen { cluster.screen }

    init?(chatInteraction: ChatInteraction) {
        guard let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI,
              let cluster = ChatInputSendClusterLoomHost(environment: environment, size: ChatInputSendModel.buttonSize) else { return nil }
        self.cluster = cluster
        self.chatInteraction = chatInteraction
        cluster.screen.role = "send"
        glassDrag.press = { [weak self] transform, motion in self?.glassPressed(transform, motion) }
        applyTheme()
        cluster.flush()
        cluster.screen.onEvent = { [weak self] name, args in self?.perform(name, Array(args.dropFirst())) }
    }

    private func perform(_ name: String, _ args: [Value]) {
        let part = args.first?.asString.flatMap(Part.init(rawValue:))
        switch (name, part) {
        case ("partRecord", _): chatInteraction.startRecording(locked: true)
        case let ("partTap", part?):
            guard part == active else { return }
            switch part {
            case .send:
                guard enabled else { return }
                ChatInputSendModel.activateSend(chatInteraction, dictating: isDictating)
            case .paid: ChatInputSendModel.activateSend(chatInteraction, dictating: isDictating)
            case .voice:
                suppressDrag = false
                guard ChatInputSendModel.toggleRecordMode(chatInteraction) else { return }
                updateVoiceIcon(animated: true)
                if let anchor = actionRegion(for: .voice) { ChatInputSendModel.showRecordModeTooltip(anchor: anchor) }
            case .stop: ChatInputSendModel.stop(chatInteraction)
            case .cancel, .progress: ChatInputSendModel.cancelInline(chatInteraction)
            case .slow: if let anchor = actionRegion(for: .slow) { ChatInputSendModel.slowModeTap(chatInteraction, anchor: anchor) }
            }
        case ("partLong", .send?):
            guard active == .send else { return }
            showSendMenu(event: nil, atPointer: true)
        case ("partLong", .voice?):
            guard active == .voice, screen.menuView != nil else { return }
            suppressDrag = true
            glassDrag.drag(0, 0, true)
            chatInteraction.startRecording(locked: false, via: .longPress)
        case let ("partMenu", part?):
            guard part == active else { return }
            if part == .send {
                showSendMenu(event: screen.menuEvent, atPointer: false)
            } else if part == .voice, let anchor = actionRegion(for: .voice),
                      let event = ChatInputSendModel.menuEvent(screen.menuEvent, anchor: anchor, atPointer: false) {
                ChatInputSendModel.showSendMenu(chatInteraction, dictating: true, event: event, anchor: anchor.view)
            }
        case let ("partDrag", part?):
            guard part == .voice || part == .stop else { return }
            let dx = CGFloat(args.count > 1 ? args[1].asDouble ?? 0 : 0)
            let dy = CGFloat(args.count > 2 ? args[2].asDouble ?? 0 : 0)
            let ended = args.count > 3 && args[3].isTruthy
            if suppressDrag {
                if ended { suppressDrag = false }
                return
            }
            if ended { return glassDrag.drag(dx, dy, true) }
            guard part == active else { return }
            glassDragPart = part
            glassDrag.drag(dx, dy, false)
        default: break
        }
    }

    private func showSendMenu(event: NSEvent?, atPointer: Bool) {
        guard let anchor = actionRegion(for: .send), let event = ChatInputSendModel.menuEvent(event, anchor: anchor, atPointer: atPointer) else { return }
        ChatInputSendModel.showSendMenu(chatInteraction, dictating: isDictating, event: event, anchor: anchor.view)
    }

    deinit {
        bubbleTicker?.invalidate()
        dictationIconWork?.cancel()
        for work in hideWork.values { work.cancel() }
    }

    var hasAppliedState: Bool { !first }

    var currentActionRegion: InteractionContentAnchor.Region? { actionRegion(for: active) }

    public var sendAnchor: ChatInputSendAnchor? {
        guard active == .send, let anchor = actionRegion(for: .send) else { return nil }
        return ChatInputSendAnchor(screen: screen, rect: { [weak self, weak view = anchor.view] in
            guard let region = self?.actionRegion(for: .send), region.view === view else { return nil }
            return region.rect
        }, icon: ChatInputSendModel.sendIcon(theme: theme, editing: editing), setIconHidden: { [weak self] hidden in
            self?.setAIRewriteIconHidden(hidden)
        })
    }

    var isHidden: Bool {
        get { screen.standaloneHidden }
        set { screen.setStandaloneHidden(newValue) }
    }

    func prepare() {
        syncAccessibilityState()
        cluster.flush()
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        applyTheme()
        cluster.flush()
    }

    func setRootGlassPress(_ press: @escaping (CATransform3D?, LoomGlassPressMotion) -> Void) { rootGlassPress = press }

    @discardableResult
    func update(state: LoomRecord, animated: Bool) -> Bool {
        let oldState = self.state
        let oldDesired = desiredSize
        let previous = active
        let plan = resolve("sendClusterTransition", [
            .record(oldState), .record(state), .string(previous.rawValue), .bool(first), .bool(animated),
        ])
        let morphs = plan["morph"]?.isTruthy == true
        self.state = state

        let next = plan["next"]?.asString.flatMap(Part.init(rawValue:)) ?? active
        if next == .cancel, !cluster.isBuilt(.cancel) { cluster.cancelIcon(theme.icons[.chatInlineDismiss]) }
        let switches = plan["update"]?.isTruthy == true
        if switches {
            active = next
            isInField = plan["inside"]?.isTruthy == true
            first = false
        }
        syncMetrics()
        let paidMotion = switches ? switchParts(from: previous, to: next, plan: plan) : nil

        syncSend(morph: morphs)
        syncAccessibilityState()
        finishDictationTransition()
        cluster.flush()
        if let paidMotion {
            cluster.paidShown(active == .paid)
            cluster.flush(animated: paidMotion)
        }
        return desiredSize != oldDesired
    }

    func updateLayout(size: NSSize) {
        cluster.layout(size: size)
        cluster.flush()
    }

    public func setAIRewriteAvailable(_ available: Bool) {
        aiRewriteAvailable = available
        syncSend()
    }

    public func setAIRewriteInProgress(_ inProgress: Bool) {
        aiRewriteInProgress = inProgress
        syncSend()
    }

    private func setAIRewriteIconHidden(_ hidden: Bool) {
        guard aiRewriteIconHidden != hidden else { return }
        aiRewriteIconHidden = hidden
        syncSend()
    }

    func setDictating(_ value: Bool, animated: Bool) {
        guard isDictating != value else { return }
        let outgoing = !value && animated && screen.hostWindow != nil && ChatInputSendModel.animatesDictation(chatInteraction.context)
        cancelDictationTransition()
        isDictating = value
        waveform = .null
        syncBubble()
        if value { update(state: ["kind": "send", "editing": false, "enabled": true, "loading": false], animated: false) }
        syncSend()
        syncWave(outgoing: outgoing)
        syncAccessibilityState()
        if outgoing { finishesDictation = true }
        cluster.flush()
    }

    public func updateDictationLevel(_ level: CGFloat) {
        guard isDictating else { return }
        if bubbleTicker != nil { updateBubble("level", level: level) }
        let animated = ChatInputSendModel.animatesDictation(chatInteraction.context)
        cluster.extra(["wave": waveRecord(on: true, animated: animated, input: level)])
        cluster.flush(animated: animated, timing: .coalesced)
    }

    public func animateDictationTransition(from origin: ChatDictationButtonOrigin) {
        cancelDictationTransition()
        guard isDictating, ChatInputSendModel.animatesDictation(chatInteraction.context), let anchor = actionRegion(for: .send), let window = anchor.view.window else { return }
        let source = anchor.view.convert(window.convertFromScreen(origin.screenFrame), from: nil)
        guard source.width > 0, source.height > 0,
              source.minX.isFinite, source.minY.isFinite, source.width.isFinite, source.height.isFinite else { return }
        let offset = NSMakePoint(source.midX - anchor.rect.midX, source.midY - anchor.rect.midY)
        let flight = resolve("sendFlight", [loomD(offset.x), loomD(offset.y), .double(CACurrentMediaTime()), "dictation"])
        var fields: [String: Value] = ["df": flight["send"] ?? .null]
        if case let .record(wave)? = flight["wave"] {
            waveReveal = wave
            fields["wave"] = waveRecord(on: isDictating, animated: false)
        }
        if let icon = origin.icon, case let .record(out)? = flight["icon"] {
            fields["di"] = .record(out.merging(["on": true, "icon": cluster.images.replaceSlot("dict", icon)]))
            let duration = out["d"]?.asDouble ?? 0
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.dictationIconWork = nil
                self.cluster.extra(["di": self.cluster.restingExtras["di"] ?? .null])
                self.cluster.flush()
            }
            dictationIconWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
        cluster.extra(fields)
        cluster.flush()
    }

    private func applyTheme() {
        let theme = self.theme
        if cluster.isBuilt(.cancel) { cluster.cancelIcon(theme.icons[.chatInlineDismiss]) }
        cluster.voice(video: chatInteraction.recordingMode == .video, animated: false)
        syncSend()
        syncAccessibilityState()
        syncMetrics()
    }

    @discardableResult
    private func switchParts(from prev: Part, to next: Part, plan: LoomRecord) -> Bool {
        if plan["releaseDrag"]?.isTruthy == true { glassDrag.drag(0, 0, true) }
        if plan["mountSend"]?.isTruthy == true { cluster.mountSendForEntrance() }
        hideWork.removeValue(forKey: next)?.cancel()
        cluster.activate(next, replacing: prev, plan: plan)
        if let delay = plan["hideDelay"]?.asDouble { scheduleHide(prev, after: delay) }
        cluster.showSend(plan["showSend"]?.isTruthy == true, motion: plan["sendMotion"]?.asString)
        return plan["animatePaid"]?.isTruthy == true
    }

    private func scheduleHide(_ part: Part, after delay: Double) {
        hideWork[part]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hideWork[part] = nil
            guard self.active != part else { return }
            self.cluster.reveal(part, false)
            self.cluster.flush()
        }
        hideWork[part] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func resolve(_ name: String, _ args: [Value]) -> LoomRecord { ChatInputRootPlanner.shared.resolve(name, args, document: screen.documentHost) }

    private func syncMetrics() {
        let tint = state["boost"] == .bool(true) ? ChatInputRootGlassLoomHost.tintValue(premiumGradient[1]) : Value.list([])
        let layout = resolve("sendClusterMetrics", [.record(state), loomD(System.backingScale), tint])
        guard let width = layout["width"]?.asDouble else { return }
        desiredSize.width = CGFloat(width)
        cluster.applyMetrics(layout)
    }

    private func syncSend(morph: Bool = false) {
        let previous = screen.value(of: "s") ?? .null
        let plan = resolve("sendIconChange", [previous, [
            "part": .string(active.rawValue), "editing": .bool(editing), "dictating": .bool(isDictating),
            "hidden": .bool(aiRewriteIconHidden), "available": .bool(aiRewriteAvailable), "busy": .bool(aiRewriteInProgress),
            "twinkle": .bool(ChatInputSendModel.animatesDictation(chatInteraction.context)), "morph": .bool(morph)
        ]])
        guard let icon = plan["icon"], icon != previous else { return }
        if let seed = plan["seed"], seed != .null {
            inCATransaction(animated: false) { _ = screen.handle("update", [seed], timing: .immediate) }
        }
        inCATransaction(animated: plan["animated"] == .bool(true)) { _ = screen.handle("update", [icon]) }
    }

    private func syncAccessibilityState() {
        cluster.extra([
            "se": .bool(enabled), "editing": .bool(editing), "dictating": .bool(isDictating),
            "assistant": .bool(chatInteraction.assistantLayout),
        ])
    }

    func updateVoiceIcon(animated: Bool) {
        cluster.voice(video: chatInteraction.recordingMode == .video, animated: animated)
        syncAccessibilityState()
        cluster.flush()
    }

    private func waveRecord(on: Bool, animated: Bool, input: CGFloat? = nil) -> Value {
        let level = input.map { loomD($0.isFinite ? $0 : 0) } ?? .null
        waveform = .record(ChatInputRootPlanner.shared.resolve("dictationWave", [
            waveform, waveReveal.map(Value.record) ?? cluster.restingExtras["wave"] ?? .null, level, .bool(on), .bool(waveFades), .bool(animated)
        ], document: screen.documentHost, cache: false))
        return waveform
    }

    private func syncWave(outgoing: Bool) {
        if isDictating {
            waveFades = ChatInputSendModel.animatesDictation(chatInteraction.context)
            cluster.extra(["wave": waveRecord(on: true, animated: false)])
            return
        }
        if waveFades && !outgoing {
            waveFades = false
            cluster.extra(["wave": waveRecord(on: true, animated: false)])
            cluster.flush()
        }
        cluster.extra(["wave": waveRecord(on: false, animated: false)])
        cluster.flush(animated: outgoing)
        waveFades = false
        waveReveal = nil
    }

    private func updateBubble(_ event: String, level: CGFloat = 0) {
        let plan = ChatInputRootPlanner.shared.resolve("dictationBubble", [
            bubble, .string(event), .double(CACurrentMediaTime()), loomD(level)
        ], document: screen.documentHost, cache: false)
        bubble = plan["state"] ?? .null
        if event == "level" { return }
        if let delay = plan["finishAfter"]?.asDouble {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.stepBubble() }
            return
        }
        if let box = ChatInputRootPlanner.rect(plan["box"]), let artwork = ChatDictationBubble.artwork(plan["points"], size: box.size) {
            cluster.extra(["bub": artwork])
        } else {
            bubbleTicker?.invalidate()
            bubbleTicker = nil
            cluster.extra(["bub": cluster.restingExtras["bub"] ?? .null])
            if !isDictating { inCATransaction(animated: true) { _ = screen.handle("capsule", [["visible": true]]) } }
        }
        cluster.flush()
    }

    private func syncBubble() {
        if isDictating, ChatInputSendModel.animatesDictation(chatInteraction.context) {
            if bubbleTicker == nil {
                bubbleTicker = LoomScreenFrames.shared.link(maxFps: 120, { [weak self] _ in self?.stepBubble() })
            }
            inCATransaction(animated: true) { _ = screen.handle("capsule", [["visible": false]]) }
            updateBubble("start")
        } else if bubbleTicker != nil {
            updateBubble("stop")
        }
    }

    private func stepBubble() { if bubbleTicker != nil { updateBubble("tick") } }

    private func cancelDictationTransition() {
        dictationIconWork?.cancel()
        dictationIconWork = nil
        waveReveal = nil
        finishesDictation = false
        cluster.extra([
            "df": cluster.restingExtras["df"] ?? .null,
            "di": cluster.restingExtras["di"] ?? .null,
        ])
    }

    private func finishDictationTransition() {
        guard finishesDictation else { return }
        finishesDictation = false
        guard active == .send else { return }
        screen.handle("fly", [cluster.flight(editing: editing, finishing: true)])
    }

    func actionRegion(for part: Part) -> InteractionContentAnchor.Region? { screen.elementRegion(part.rawValue, requireWindow: true) }

    private func glassPressed(_ transform: CATransform3D?, _ motion: LoomGlassPressMotion) {
        rootGlassPress?(transform, motion)
        cluster.pressContent(glassDragPart, transform: transform, motion: motion)
    }
}
