import Cocoa
import AppAnalytics
import TGUIKit
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InAppSettings
import Localization
import ColorPalette
import MessageTextUtils
import LoomCore
import LoomUI

protocol ChatInputSendControlling: AnyObject {
    var isInField: Bool { get }
    var hasAppliedState: Bool { get }
    var desiredSize: NSSize { get }
    var currentActionView: NSView { get }
    var aiRewriteSend: ChatAIRewriteSendAnchor? { get }
    var isHidden: Bool { get set }
    @discardableResult func update(state: ChatInputSendModel.State, animated: Bool) -> Bool
    func updateLayout(size: NSSize, field: NSSize)
    func updateLocalizationAndTheme(theme: PresentationTheme)
    func prepare(with chatInteraction: ChatInteraction)
    func setDictating(_ value: Bool, animated: Bool)
    func updateDictationLevel(_ level: CGFloat)
    func animateDictationTransition(from origin: ChatDictationButtonOrigin)
    func setAIRewriteAvailable(_ available: Bool)
    func setAIRewriteInProgress(_ inProgress: Bool)
    func setMediaActionInnerGlassHidden(_ hidden: Bool)
    func setRootGlassPress(_ press: @escaping (CATransform3D?, LoomGlassPressMotion) -> Void)
}

extension ChatInputSendControlling {
    func setDictating(_ value: Bool) {
        setDictating(value, animated: false)
    }
}

final class ChatInputSendProvider: ChatInputSendControlling {
    typealias State = ChatInputSendModel.State
    typealias Part = ChatInputSendClusterLoomHost.Part

    let cluster: ChatInputSendClusterLoomHost
    let chatInteraction: ChatInteraction
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        chatInputResolvedTheme(chatTheme)
    }
    private var sendPart: ChatInputSendClusterSendPart?
    private(set) var state: State = .initial
    private(set) var active: Part = .voice
    private var first = true
    private var slotSize = ChatInputSendModel.buttonSize
    private var fieldSize = ChatInputSendModel.fieldSize
    private var slowWidth: CGFloat = ChatInputSendModel.buttonSize.width
    private var slowText: String?
    private var slowIsBoost = false
    private var paidWidth: CGFloat = ChatInputSendModel.fieldSize.width
    private var paidButton: ChatInputPaidStarsLoomHost?
    private var paidAmount: Int64?
    private struct Labels: Equatable {
        let language: ObjectIdentifier
        let sendEnabled: Bool
        let send: String
        let voice: String
    }
    private var lastLabels: Labels?
    private(set) var isDictating = false
    private var aiRewriteAvailable = false
    private var aiRewriteInProgress = false
    private var aiRewriteIconHidden = false
    private var sparkles = false
    private var waveform = ChatDictationWaveform()
    private var waveFades = false
    private var waveReveal: (since: Value, o: Value, t: Value, d: Value)?
    private var bubble: ChatInputSendBubbleMotion?
    private var bubbleTicker: ChatDictationRevealTicker?
    private var capsuleVisible = true
    private var finishesDictation = false
    private var dictationIconWork: DispatchWorkItem?
    private var hideWork: [Part: DispatchWorkItem] = [:]
    let glassDrag = ChatInputGlassDrag()
    var glassDragPart: Part = .voice
    var suppressDrag = false
    private var rootGlassPress: ((CATransform3D?, LoomGlassPressMotion) -> Void)?
    private let anchorView = ChatInputDocumentMenuAnchor()

    var view: NSView {
        cluster.screen.view
    }

    var screen: ChatInputPartScreen {
        cluster.screen
    }

    init?(chatInteraction: ChatInteraction) {
        weak var owner: ChatInputSendProvider?
        guard let cluster = ChatInputSendClusterLoomHost(context: chatInteraction.context, size: ChatInputSendModel.buttonSize, libraries: ChatInputSendLoomLibrary.make { owner }, media: { element, _ in
            element.style.image == "chatInput:paidStars" ? owner?.paidButton : nil
        }) else { return nil }
        self.cluster = cluster
        self.chatInteraction = chatInteraction
        cluster.placesView = false
        cluster.screen.role = "send"
        cluster.extra(["doc": .bool(true)])
        glassDrag.press = { [weak self] transform, motion in
            self?.glassPressed(transform, motion)
        }
        cluster.build(.voice, on: true)
        applyTheme()
        buildSendIfNeeded(editing: false, shown: false)
        cluster.flush()
        owner = self
    }

    deinit {
        bubbleTicker?.invalidate()
        dictationIconWork?.cancel()
        for work in hideWork.values {
            work.cancel()
        }
    }

    var isInField: Bool {
        ChatInputSendModel.isField(active)
    }

    var hasAppliedState: Bool {
        !first
    }

    var desiredSize: NSSize {
        ChatInputSendModel.desiredSize(active: active, state: state, slowWidth: slowWidth, paidWidth: paidWidth)
    }

    var currentActionView: NSView {
        actionAnchor(for: active) ?? view
    }

    var aiRewriteSend: ChatAIRewriteSendAnchor? {
        guard active == .send, let anchor = actionAnchor(for: .send) else { return nil }
        anchor.wantsLayer = true
        return ChatAIRewriteSendAnchor(view: anchor, icon: ChatInputSendModel.sendIcon(theme: theme, editing: state.isEditing), setIconHidden: { [weak self] hidden in
            self?.setAIRewriteIconHidden(hidden)
        })
    }

    var isHidden: Bool {
        get { view.isHidden }
        set { view.isHidden = newValue }
    }

    func prepare(with chatInteraction: ChatInteraction) {
        syncLabels()
        cluster.flush()
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        applyTheme()
        cluster.flush()
    }

    func setMediaActionInnerGlassHidden(_ hidden: Bool) {
    }

    func setRootGlassPress(_ press: @escaping (CATransform3D?, LoomGlassPressMotion) -> Void) {
        rootGlassPress = press
    }

    @discardableResult
    func update(state: State, animated: Bool) -> Bool {
        let oldState = self.state
        let oldDesired = desiredSize
        self.state = state
        let morphs = ChatInputSendModel.morphsIcon(old: oldState, new: state, animated: animated, first: first)

        if case let .slowMode(text, isBoost) = state.kind, slowText != text || slowIsBoost != isBoost {
            slowText = text
            slowIsBoost = isBoost
            slowWidth = ChatInputSendModel.slowModeSize(text).width
        }
        if case let .paidStars(amount) = state.kind {
            if paidAmount != amount {
                applyPaid(amount)
            }
        } else {
            paidAmount = nil
        }

        let next = ChatInputSendModel.activePart(state)
        ensureBuilt(next, editing: morphs ? oldState.isEditing : state.isEditing, shown: !(animated && !first && active != .send))
        placeAll()
        syncSlow()

        var paidMotion: Bool?
        if first || ChatInputSendModel.kindChanged(oldState, state) || active != next {
            let prev = active
            active = next
            let anim = animated && !first && prev != next
            first = false
            paidMotion = switchParts(from: prev, to: next, animated: anim)
        }

        syncSend(morph: morphs)
        syncSparkles()
        syncLabels()
        finishDictationTransition()
        cluster.flush()
        if let paidMotion {
            cluster.paidShown(active == .paid)
            cluster.flush(animated: paidMotion)
        }
        return desiredSize != oldDesired
    }

    func updateLayout(size: NSSize, field: NSSize) {
        if slotSize != size || fieldSize != field {
            slotSize = size
            fieldSize = field
            syncSend(morph: false)
            if let paidAmount { applyPaid(paidAmount) }
            if cluster.isBuilt(.stop) {
                cluster.icon(.stop, image: ChatInputSendModel.stopIcon(theme: theme), size: frame(.stop).size)
            }
        }
        placeAll()
        syncSlow()
        cluster.layout(size: size)
        cluster.flush()
    }

    func setAIRewriteAvailable(_ available: Bool) {
        aiRewriteAvailable = available
        syncSparkles()
    }

    func setAIRewriteInProgress(_ inProgress: Bool) {
        aiRewriteInProgress = inProgress
        syncSparkles()
    }

    private func setAIRewriteIconHidden(_ hidden: Bool) {
        guard aiRewriteIconHidden != hidden else { return }
        aiRewriteIconHidden = hidden
        syncSend(morph: false)
    }

    func setDictating(_ value: Bool, animated: Bool) {
        guard isDictating != value else { return }
        let outgoing = !value && animated && view.window != nil && ChatInputSendModel.animatesDictation(chatInteraction.context)
        cancelDictationTransition()
        isDictating = value
        waveform = ChatDictationWaveform()
        syncBubble()
        if value {
            update(state: State(kind: .send, isEditing: false, isSendEnabled: true, isInlineLoading: false), animated: false)
        }
        syncSend(morph: false)
        syncWave(outgoing: outgoing)
        syncLabels()
        if outgoing {
            finishesDictation = true
        }
        cluster.flush()
    }

    func updateDictationLevel(_ level: CGFloat) {
        guard isDictating else { return }
        waveform.update(level)
        bubble?.update(level: level)
        let animated = ChatInputSendModel.animatesDictation(chatInteraction.context)
        cluster.extra(["wave": waveRecord(on: true, animated: animated)])
        cluster.flush(animated: animated, timing: .coalesced)
    }

    func animateDictationTransition(from origin: ChatDictationButtonOrigin) {
        cancelDictationTransition()
        guard isDictating, ChatInputSendModel.animatesDictation(chatInteraction.context), let anchor = actionAnchor(for: .send), let window = anchor.window else { return }
        let source = anchor.convert(window.convertFromScreen(origin.screenFrame), from: nil)
        guard source.width > 0, source.height > 0,
              source.minX.isFinite, source.minY.isFinite, source.width.isFinite, source.height.isFinite else { return }
        let offset = NSMakePoint(source.midX - anchor.bounds.midX, source.midY - anchor.bounds.midY)
        let flight = ChatInputSendModel.dictationFlight(offset: offset, now: CACurrentMediaTime())
        var fields: [String: Value] = ["df": flight.send]
        if case let .record(wave) = flight.wave {
            waveReveal = (since: wave["since"] ?? .double(0), o: wave["o"] ?? .list([]), t: wave["t"] ?? .list([]), d: wave["d"] ?? .double(0.01))
            fields["wave"] = waveRecord(on: isDictating, animated: false)
        }
        if let icon = origin.icon, case let .record(out) = flight.icon {
            cluster.images.dictation = icon
            fields["di"] = .record(LoomRecord([
                "on": .bool(true),
                "icon": .string(ChatInputSendLoomImages.name("dict", icon)),
                "since": out["since"] ?? .double(0),
                "o": out["o"] ?? .list([]),
                "t": out["t"] ?? .list([]),
                "d": out["d"] ?? .double(0.01),
            ]))
            let duration = out["d"]?.asDouble ?? 0
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.dictationIconWork = nil
                self.cluster.extra(["di": ChatInputSendClusterLoomHost.restingExtras["di"] ?? .null])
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
        if cluster.isBuilt(.stop) {
            cluster.icon(.stop, image: ChatInputSendModel.stopIcon(theme: theme), size: frame(.stop).size)
        }
        if cluster.isBuilt(.cancel) {
            cluster.icon(.cancel, image: theme.icons.chatInlineDismiss, size: frame(.cancel).size)
        }
        cluster.voice(video: chatInteraction.recordingMode == .video, color: theme.colors.text, animated: false)
        applyCapsule()
        syncSend(morph: false)
        if let paidAmount {
            applyPaid(paidAmount)
        }
        syncSlow()
        syncLabels()
        cluster.extra(["pgc": .string(ChatInputAccessoryLoomContent.color(theme.colors.grayIcon))])
        placeAll()
    }

    private func ensureBuilt(_ part: Part, editing: Bool, shown: Bool) {
        switch part {
        case .send:
            buildSendIfNeeded(editing: editing, shown: shown)
        case .stop:
            guard !cluster.isBuilt(.stop) else { return }
            cluster.build(.stop, on: false)
            cluster.icon(.stop, image: ChatInputSendModel.stopIcon(theme: theme), size: frame(.stop).size)
        case .cancel:
            guard !cluster.isBuilt(.cancel) else { return }
            cluster.build(.cancel, on: false)
            cluster.icon(.cancel, image: theme.icons.chatInlineDismiss, size: frame(.cancel).size)
        case .voice, .slow, .progress, .paid:
            cluster.build(part, on: false)
        }
    }

    private func buildSendIfNeeded(editing: Bool, shown: Bool) {
        guard sendPart == nil else { return }
        let capsule = ChatInputSendModel.capsule(theme: theme, visible: capsuleVisible)
        sendPart = cluster.buildSend(editing: editing, hidden: isDictating || aiRewriteIconHidden, sparkles: sparkles, twinkle: ChatInputSendModel.twinkles(chatInteraction.context), theme: theme, size: fieldSize, capsule: capsule, shown: shown, pressed: false, on: active == .send, frame: frame(.send))
    }

    @discardableResult
    private func switchParts(from prev: Part, to next: Part, animated: Bool) -> Bool {
        if prev != next, prev == .voice || prev == .stop {
            glassDrag.drag(0, 0, true)
        }
        let field = ChatInputSendModel.isField(next) || ChatInputSendModel.isField(prev)
        let motion = ChatInputSendModel.transitions(fieldInvolved: field, animated: animated)
        if animated, next == .send {
            cluster.mountSendForEntrance()
        }
        for part in Part.allCases where cluster.isBuilt(part) {
            if part == next {
                hideWork[part]?.cancel()
                hideWork[part] = nil
                cluster.reveal(part, true)
                if prev == next {
                    cluster.visible(part, true, transition: nil, reset: false)
                } else {
                    cluster.visible(part, true, transition: motion.appear, reset: !animated)
                }
            } else if part == prev {
                cluster.visible(part, false, transition: motion.disappear, reset: !animated)
                if animated {
                    scheduleHide(part, after: ChatInputSendModel.hideDelay(fieldInvolved: field))
                } else {
                    hideWork[part]?.cancel()
                    hideWork[part] = nil
                    cluster.reveal(part, false)
                }
            } else if cluster.isOn(part) {
                cluster.visible(part, false, transition: nil, reset: true)
                hideWork[part]?.cancel()
                hideWork[part] = nil
                cluster.reveal(part, false)
            }
        }
        cluster.flush()
        if animated && field {
            if next == .send {
                if !state.isEditing {
                    sendPart?.show(true, flight: ChatInputSendLoomHost.flightRecord(from: ChatInputSendModel.planeFlightOffset, stiffness: ChatInputSendModel.fieldSpringStiffness, damping: ChatInputSendModel.fieldSpringDamping, revealDelay: nil))
                } else {
                    sendPart?.field(shown: true, animated: true)
                }
            }
            if prev == .send {
                sendPart?.field(shown: false, animated: true)
            }
        }
        if !(animated && field && (next == .send || prev == .send)) {
            sendPart?.field(shown: next == .send, animated: false)
        }
        return animated && field && (next == .paid || prev == .paid)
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

    private func frame(_ part: Part) -> NSRect {
        ChatInputSendModel.partFrame(part, slot: slotSize, cancelIcon: theme.icons.chatInlineDismiss.backingSize, paidWidth: paidWidth, field: fieldSize)
    }

    private func placeAll() {
        for part in Part.allCases where cluster.isBuilt(part) {
            cluster.place(part, frame: frame(part))
        }
    }

    private func applyPaid(_ amount: Int64) {
        let content = ChatInputSendModel.paidContent(price: amount, theme: theme)
        let size = NSSize(width: content.width, height: fieldSize.height)
        let label = L.voiceOver.messageContextSend
        if let paidButton {
            paidButton.update(price: amount, theme: theme, text: content.text, size: size, label: label, animated: false)
        } else {
            paidButton = ChatInputPaidStarsLoomHost(context: chatInteraction.context, price: amount, theme: theme, text: content.text, size: size, label: label)
            paidButton?.onSend = { [weak self] in
                guard let self, active == .paid else { return }
                ChatInputSendModel.activateSend(chatInteraction, dictating: isDictating)
            }
        }
        paidAmount = amount
        paidWidth = content.width
    }

    private func syncSlow() {
        guard let slowText, cluster.isBuilt(.slow) else { return }
        let color: NSColor = slowIsBoost ? .white : theme.colors.grayIcon
        cluster.slow(text: slowText, color: color, size: frame(.slow).size)
        cluster.slowBoost(slowIsBoost ? premiumGradient[1] : nil)
    }

    private func applyCapsule() {
        let capsule = ChatInputSendModel.capsule(theme: theme, visible: capsuleVisible)
        sendPart?.capsule(visible: capsule.visible, fill: capsule.fill, pressedFill: capsule.pressedFill, radius: capsule.radius)
    }

    private func syncSend(morph: Bool) {
        sendPart?.update(editing: state.isEditing, hidden: isDictating || aiRewriteIconHidden, morph: morph, sparkles: sparkles, twinkle: ChatInputSendModel.twinkles(chatInteraction.context), theme: theme, size: fieldSize)
    }

    private func syncSparkles() {
        let show = ChatInputSendModel.wantsSparkles(available: aiRewriteAvailable, inProgress: aiRewriteInProgress, dictating: isDictating, editing: state.isEditing) && active == .send
        guard show != sparkles else { return }
        sparkles = show
        syncSend(morph: false)
    }

    private func syncLabels() {
        let labels = Labels(language: ObjectIdentifier(appCurrentLanguage), sendEnabled: state.isSendEnabled,
                            send: ChatInputSendModel.sendLabel(dictating: isDictating, editing: state.isEditing),
                            voice: ChatInputSendModel.voiceLabel(chatInteraction))
        guard labels != lastLabels else { return }
        lastLabels = labels
        cluster.extra([
            "se": .bool(labels.sendEnabled),
            "lSend": .string(labels.send),
            "lVoice": .string(labels.voice),
            "hVoice": .string(L.voiceOver.chatRecordModeHint),
            "lRecord": .string(L.voiceOver.chatRecord),
            "lStop": .string(L.voiceOver.chatStop),
            "lCancel": .string(L.voiceOver.commonCancel),
            "lProgress": .string(L.voiceOver.commonCancel),
            "vProgress": .string(L.voiceOver.commonLoading),
        ])
    }

    func updateVoiceIcon(animated: Bool) {
        cluster.voice(video: chatInteraction.recordingMode == .video, color: theme.colors.text, animated: animated)
        syncLabels()
        cluster.flush()
    }

    private func waveRecord(on: Bool, animated: Bool) -> Value {
        let reveal: (since: Value, o: Value, t: Value, d: Value) = waveReveal ?? (since: .double(0), o: .list([.double(1), .double(1)]), t: .list([.double(0), .double(1)]), d: .double(0.01))
        let bars = ChatInputSendModel.waveBars(waveform, size: ChatInputSendModel.dictationWaveFrame.size).enumerated().map { index, bar -> Value in
            guard case let .list(values) = bar else { return bar }
            return .list(values + [.int(index)])
        }
        return .record(LoomRecord([
            "on": .bool(on),
            "fade": .bool(waveFades),
            "ad": .double(animated ? ChatInputSendModel.waveLevelDuration : 0),
            "bars": .list(bars),
            "since": reveal.since,
            "o": reveal.o,
            "t": reveal.t,
            "d": reveal.d,
        ]))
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

    private func syncBubble() {
        let animated = ChatInputSendModel.animatesDictation(chatInteraction.context)
        let now = CACurrentMediaTime()
        if isDictating, animated {
            if var motion = bubble {
                motion.restart(now: now)
                bubble = motion
            } else {
                bubble = ChatInputSendBubbleMotion(now: now)
            }
            if bubbleTicker == nil {
                bubbleTicker = ChatDictationRevealTicker(view: view, tick: { [weak self] in
                    self?.stepBubble()
                })
            }
            capsuleVisible = false
            applyCapsule()
            stepBubble()
        } else if var motion = bubble {
            motion.stop(now: now)
            bubble = motion
            DispatchQueue.main.asyncAfter(deadline: .now() + ChatInputSendBubbleMotion.settleDuration + 0.05) { [weak self] in
                self?.stepBubble()
            }
        }
    }

    private func stepBubble() {
        guard var motion = bubble else { return }
        if let step = motion.step(now: CACurrentMediaTime()) {
            bubble = motion
            cluster.extra(["bub": .record(LoomRecord([
                "on": .bool(true),
                "d": .string(ChatInputSendModel.svgPath(step.path, box: ChatInputSendBubbleMotion.size)),
                "fill": .string(ChatInputAccessoryLoomContent.color(theme.colors.accent)),
                "gx": .double(Double(step.gloss.minX)),
                "gy": .double(Double(step.gloss.minY)),
                "gw": .double(Double(step.gloss.width)),
                "gh": .double(Double(step.gloss.height)),
            ]))])
            cluster.flush()
            return
        }
        bubble = nil
        bubbleTicker?.invalidate()
        bubbleTicker = nil
        cluster.extra(["bub": ChatInputSendClusterLoomHost.restingExtras["bub"] ?? .null])
        if !isDictating {
            capsuleVisible = true
            applyCapsule()
        }
        cluster.flush()
    }

    private func cancelDictationTransition() {
        dictationIconWork?.cancel()
        dictationIconWork = nil
        waveReveal = nil
        finishesDictation = false
        cluster.extra([
            "df": ChatInputSendModel.restingFlight,
            "di": ChatInputSendClusterLoomHost.restingExtras["di"] ?? .null,
        ])
    }

    private func finishDictationTransition() {
        guard finishesDictation else { return }
        finishesDictation = false
        guard active == .send else { return }
        sendPart?.fly(from: state.isEditing ? .zero : ChatInputSendModel.planeFlightOffset, stiffness: ChatInputSendModel.fieldSpringStiffness, damping: ChatInputSendModel.fieldSpringDamping, revealDelay: ChatInputSendModel.dictationFinishRevealDelay)
    }

    func actionAnchor(for part: Part) -> NSView? {
        let base: NSView
        if let anchor = cluster.screen.menuAnchor {
            base = anchor
        } else if view.window != nil {
            base = view
        } else {
            return nil
        }
        if anchorView.superview !== base {
            anchorView.removeFromSuperview()
            base.addSubview(anchorView)
        }
        anchorView.frame = frame(part)
        return anchorView
    }

    private func glassPressed(_ transform: CATransform3D?, _ motion: LoomGlassPressMotion) {
        if let rootGlassPress {
            rootGlassPress(transform, motion)
        } else {
            _ = cluster.screen.forwardGlassPress(id: "glass.voice", transform: transform, motion: motion)
        }
        cluster.pressContent(glassDragPart, transform: transform, motion: motion)
    }
}
