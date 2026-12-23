import Foundation
import InputDataUI
import ChatCore
import TelegramTheme
import LoomCore
import LoomUI

public final class ChatInputSendProvider {
    enum Part: String { case voice, send, stop, cancel, slow, progress, paid }

    let screen: ChatInputPartScreen
    let chatInteraction: ChatInteraction
    private let images = ChatInputLoomImageMap(prefix: "chatCluster")
    private var chatTheme: TelegramPresentationTheme?
    private var facts: LoomRecord = ["active": "voice", "width": 40, "enabled": true]
    var active: Part { facts["active"]?.asString.flatMap(Part.init(rawValue:)) ?? .voice }
    var isInField: Bool { facts["inside"] == .bool(true) }
    var width: CGFloat { facts.length("width") }
    private(set) var isDictating = false
    private var bubble: Value = .null
    private var bubbleTicker: LoomFrameLink?
    private let glassDrag = ChatInputGlassDrag()
    private var glassDragPart: Part = .voice
    private var suppressDrag = false
    var rootGlassPress: ChatInputGlassPress?
    var isHidden = false

    private var animates: Bool { ChatInputSendModel.animatesDictation(chatInteraction.context) }

    init(chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        screen = ChatInputPartScreen(kind: "sendcluster", state: [:], images: images)
        glassDrag.press = { [weak self] transform, motion in
            guard let self else { return }
            self.rootGlassPress?(transform, motion)
            guard let presenter = self.screen.presenter else { return }
            presenter.view.pressGlass(id: presenter.prefix + self.glassDragPart.rawValue + ".press", transform: transform, motion: motion)
        }
        screen.onEvent = { [weak self] name, args in self?.perform(name, Array(args.dropFirst())) }
    }

    func attach(to document: ChatInputDocumentHost) {
        screen.attach(to: document, role: "send")
        prepare()
    }

    private func perform(_ name: String, _ args: [Value]) {
        let part = args.first?.asString.flatMap(Part.init(rawValue:))
        switch (name, part) {
        case ("partRecord", _): chatInteraction.startRecording(locked: true)
        case let ("partTap", part?):
            guard part == active else { return }
            switch part {
            case .send:
                guard facts["enabled"] == .bool(true) else { return }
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
            showSendMenu(atPointer: true)
        case ("partLong", .voice?):
            guard active == .voice, screen.menuView != nil else { return }
            suppressDrag = true
            glassDrag.drag(0, 0, true)
            chatInteraction.startRecording(locked: false, via: .longPress)
        case let ("partMenu", part?):
            guard part == active else { return }
            if part == .send {
                showSendMenu(atPointer: false)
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

    private func showSendMenu(atPointer: Bool) {
        guard let anchor = actionRegion(for: .send), let event = ChatInputSendModel.menuEvent(atPointer ? nil : screen.menuEvent, anchor: anchor, atPointer: atPointer) else { return }
        ChatInputSendModel.showSendMenu(chatInteraction, dictating: isDictating, event: event, anchor: anchor.view)
    }

    deinit { bubbleTicker?.invalidate() }

    var currentActionRegion: InteractionContentAnchor.Region? { actionRegion(for: active) }

    public var sendAnchor: ChatInputSendAnchor? {
        guard active == .send, let anchor = actionRegion(for: .send) else { return nil }
        return ChatInputSendAnchor(screen: screen, rect: { [weak self, weak view = anchor.view] in
            guard let region = self?.actionRegion(for: .send), region.view === view else { return nil }
            return region.rect
        }, icon: ChatInputSendModel.sendIcon(theme: chatInputResolvedTheme(chatTheme), editing: facts["editing"] == .bool(true)), setIconHidden: { [weak self] hidden in
            self?.flag(["hidden": .bool(hidden)])
        })
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        prepare()
    }

    @discardableResult
    private func drive(_ name: String, _ args: [Value]) -> LoomRecord {
        guard let plan = screen.documentHost?.drive(name, args) else { return LoomRecord() }
        if plan["active"] != nil { facts = plan }
        if plan["releaseDrag"] == .bool(true) { glassDrag.drag(0, 0, true) }
        return plan
    }

    private func options(animated: Bool) -> Value {
        ["animated": .bool(animated), "window": .bool(screen.hostWindow != nil), "normal": .bool(chatInteraction.presentation.state == .normal),
         "scale": loomD(System.backingScale), "tint": ChatInputRootGlassLoomHost.tintValue(premiumGradient[1].cgColor), "twinkle": .bool(animates)]
    }

    private func flag(_ flags: LoomRecord, animated: Bool = false) { drive("sendFlags", [.record(flags), .bool(animated)]) }

    func prepare() { updateVoiceIcon(animated: false) }

    func updateVoiceIcon(animated: Bool) {
        flag(["video": .bool(chatInteraction.recordingMode == .video), "assistant": .bool(chatInteraction.assistantLayout), "twinkle": .bool(animates)], animated: animated)
    }

    func update(_ state: Value, animated: Bool) -> LoomRecord { drive("sendUpdate", [state, options(animated: animated), composerNow]) }

    public func setAIRewriteAvailable(_ available: Bool) { flag(["available": .bool(available)]) }

    public func setAIRewriteInProgress(_ inProgress: Bool) { flag(["busy": .bool(inProgress)]) }

    func setDictating(_ value: Bool, animated: Bool) {
        guard isDictating != value else { return }
        isDictating = value
        drive("sendDictating", [.bool(value), options(animated: !value && animated && screen.hostWindow != nil && animates), composerNow])
        syncBubble()
    }

    public func updateDictationLevel(_ level: CGFloat) {
        guard isDictating else { return }
        if bubbleTicker != nil { updateBubble("level", level: level) }
        screen.documentHost?.planningRuntime.handle("sendLevel", [loomD(level.isFinite ? level : 0), .bool(animates)])
    }

    public func animateDictationTransition(from origin: ChatDictationButtonOrigin) {
        guard isDictating, animates, let anchor = actionRegion(for: .send), let window = anchor.view.window else { return }
        let source = anchor.view.convert(window.convertFromScreen(origin.screenFrame), from: nil)
        guard source.width > 0, source.height > 0,
              source.minX.isFinite, source.minY.isFinite, source.width.isFinite, source.height.isFinite else { return }
        drive("sendDictationFlight", [loomD(source.midX - anchor.rect.midX), loomD(source.midY - anchor.rect.midY),
                                      composerNow, images.replaceSlot("dict", origin.icon)])
    }

    private func updateBubble(_ event: String, level: CGFloat = 0) {
        let plan = ChatInputRootPlanner.shared.resolve("dictationBubble", [
            bubble, .string(event), composerNow, loomD(level)
        ], document: screen.documentHost, cache: false)
        bubble = plan["state"] ?? .null
        if event == "level" { return }
        if let delay = plan["finishAfter"]?.asDouble {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.stepBubble() }
            return
        }
        if let artwork = plan["art"] {
            drive("sendBubble", [artwork])
        } else {
            bubbleTicker?.invalidate()
            bubbleTicker = nil
            drive("sendBubble", [.null])
        }
    }

    private func syncBubble() {
        if isDictating, animates {
            if bubbleTicker == nil {
                bubbleTicker = LoomScreenFrames.shared.link(maxFps: 120, { [weak self] _ in self?.stepBubble() })
            }
            updateBubble("start")
        } else if bubbleTicker != nil {
            updateBubble("stop")
        }
    }

    private func stepBubble() { if bubbleTicker != nil { updateBubble("tick") } }

    func actionRegion(for part: Part) -> InteractionContentAnchor.Region? { screen.elementRegion(part.rawValue, requireWindow: true) }
}
