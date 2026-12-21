import TelegramUtils
import InputDataUI

import Cocoa
import ChatHeaderPanels
import LoomAppKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramMedia
import LoomCore
import LoomUI

enum ChatScreenText {
    static func size(_ value: Value?) -> NSSize {
        guard case let .record(record)? = value else { return .zero }
        return NSSize(width: record["tw"]?.asFiniteDouble ?? 0, height: record["th"]?.asFiniteDouble ?? 0)
    }
}

enum ChatScreenEdge {
    struct Blur {
        var rect: NSRect
        var edgeSize: CGFloat
        var radius: CGFloat = 1
    }

    private static func rectFacts(_ rect: CGRect) -> Value {
        .record([
            "x": .double(Double(rect.minX)), "y": .double(Double(rect.minY)),
            "w": .double(Double(rect.width)), "h": .double(Double(rect.height))
        ])
    }

    static func facts(id: String, color: NSColor, alpha: CGFloat, edgeSize: CGFloat, rect: NSRect, blur: Blur?, horizontalFade: CGFloat) -> Value {
        let rgb = color.loomHex(in: .sRGB).map { String($0.prefix(7)) }
        let blurValue: Value = blur.map {
            .record([
                "rect": rectFacts($0.rect),
                "size": .double(Double($0.edgeSize)),
                "radius": .double(Double($0.radius))
            ])
        } ?? .null
        return .record([
            "id": .string(id),
            "frame": rectFacts(rect),
            "rgb": rgb.map(Value.string) ?? .null,
            "alpha": .double(Double(alpha)),
            "edgeSize": .double(Double(edgeSize)),
            "blur": blurValue,
            "horizontalFade": .double(Double(horizontalFade))
        ])
    }
}

struct ChatScreenOverlayPlacement {
    let layout: ChatScreenLoomLayout?
    let width: CGFloat
    let bar: CGFloat
    let panels: CGFloat
    let overflow: CGFloat

    var metrics: LoomRecord? {
        layout?.request("overlayMetrics", [.double(Double(width))])
    }

    func frame(_ kind: String, size: NSSize, info: NSSize? = nil, action: CGFloat? = nil, initial: Bool = false) -> NSRect {
        func dimensions(_ size: NSSize) -> Value {
            .list([.double(Double(size.width)), .double(Double(size.height))])
        }
        let request = layout?.request("overlay", [
            .string(kind), .double(Double(width)), .double(Double(bar)), .double(Double(panels)),
            .double(Double(overflow)), .bool(initial), dimensions(size), info.map(dimensions) ?? .null,
            action.map { .double(Double($0)) } ?? .null
        ])
        return ChatScreenLoomLayout.rect(request?["frame"]) ?? .zero
    }
}

final class ChatScreenOverlays: LoomRuntimeDelegate {
    private static let transientDocument = try? LoomScreenSource.bundled(id: "chat.screen.transient-overlays", bundle: .module).bundledDocument()

    private var metrics: LoomRecord? {
        didSet { transient?.handle("metrics", [.record(metrics ?? LoomRecord())]) }
    }
    var duration: Double { metrics?["duration"]?.asFiniteDouble ?? 0 }
    private var timeout: Double { metrics?["timeout"]?.asFiniteDouble ?? 0 }

    struct StarUndo: Equatable {
        var frame: NSRect
        var countdown: Int
        var title: Value
        var info: Value
        var undo: Value
        var accent: Value
    }

    enum VideoSource {
        case proccessing(Message)
        case published(Message)
    }

    var push: ((ContainedViewLayoutTransition) -> Void)?
    var setVideoThumbnail: ((LoomMediaImages.Item?) -> Void)?

    private(set) var star: StarUndo?

    private var revision = 0
    private var transient: LoomRuntime?
    private var transientWake: PlatformObservation?
    private var toastAction: (() -> Void)?
    private weak var layout: ChatScreenLoomLayout?
    private var starLifetime: ChatScreenStarsLifetime?
    private var starUndo: (() -> Void)?
    private var videoView: (() -> Void)?

    init(layout: ChatScreenLoomLayout?) {
        self.layout = layout
    }

    deinit { releaseTransient() }

    private func next() -> Int {
        revision += 1
        return revision
    }

    private func transientPolicy() -> LoomRuntime? {
        if let transient { return transient }
        guard let document = Self.transientDocument else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.delegate = self
        transient = runtime
        transientWake = Platform.current.workspace.observe(.didWake) { [weak runtime] in
            runtime?.handle("wake", [.double(Date().timeIntervalSince1970)])
        }
        return runtime
    }

    private func releaseTransient() {
        transientWake?.cancel()
        transientWake = nil
        transient = nil
    }

    private static func transition(_ values: [Value]) -> ContainedViewLayoutTransition {
        guard values.count == 2, let duration = values[0].asFiniteDouble, duration > 0 else { return .immediate }
        return .animated(duration: duration, curve: values[1].asString == "spring" ? .spring : .easeOut)
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        switch name {
        case "publish": push?(Self.transition(args))
        case "toastAction": toastAction?()
        case "videoAction": videoView?()
        case "toastClosed": toastAction = nil
        case "videoClosed": videoView = nil
        case "idle":
            if transient === runtime { releaseTransient() }
        default: break
        }
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

    func showToast(text: String, action: (() -> Void)?, timeout: Double, placement: ChatScreenOverlayPlacement, animated: Bool) {
        guard let runtime = transientPolicy(), let copy = layout?.request("toastCopy", [.string(text), .double(Double(placement.width))]) else { return }
        metrics = placement.metrics
        let frame = placement.frame("toast", size: ChatScreenText.size(.record(copy)), initial: true)
        toastAction = action
        runtime.handle("presentToast", [.int(next()), .record(copy), ChatScreenLoomLayout.rectValue(frame),
                                        .bool(action != nil), .bool(animated), .double(timeout), .double(Date().timeIntervalSince1970)])
    }

    func tapToast() {
        transient?.handle("tapToast")
    }

    func removeToast(animated: Bool) {
        transient?.handle("removeToast", [.bool(animated)])
    }

    func updateStars(messageId: EngineMessage.Id, count: Int32, placement: ChatScreenOverlayPlacement, undo: @escaping () -> Void) -> Bool {
        let key: Value = .list([
            .string(String(messageId.peerId.toInt64())),
            .int(Int(messageId.namespace)),
            .int(Int(messageId.id))
        ])
        guard let lifetime = starLifetime ?? ChatScreenStarsLifetime(finished: { [weak self] countdown, undo in
            self?.finishStar(countdown: countdown, undo: undo)
        }), let plan = layout?.request("showStarOverlay", [key, .int(Int(count)), .string(TelegramThemeHooks.shared.darkAppearance().colors.accent.loomSRGBHex)]),
              let title = plan["title"], let info = plan["info"], let undoText = plan["undo"] else { return false }
        metrics = placement.metrics
        let deadline = Date().timeIntervalSince1970 + timeout
        let countdown = next()
        starUndo = undo

        star = StarUndo(
            frame: placement.frame("stars", size: ChatScreenText.size(title), info: ChatScreenText.size(info), action: ChatScreenText.size(undoText).width, initial: true),
            countdown: countdown,
            title: title,
            info: info,
            undo: undoText,
            accent: plan["accent"] ?? .null
        )
        starLifetime = lifetime
        lifetime.present(countdown: countdown, deadline: deadline)
        return plan["animated"]?.isTruthy == true
    }

    func tapStar() {
        starLifetime?.dismiss(undo: true)
    }

    func removeStar() {
        starLifetime?.dismiss(undo: false)
    }

    private func finishStar(countdown: Int, undo: Bool) {
        guard star?.countdown == countdown else { return }
        let action = undo ? starUndo : nil
        _ = layout?.request("resetStarOverlay", [])
        starLifetime = nil
        starUndo = nil
        star = nil
        action?()
        push?(.animated(duration: duration, curve: .easeOut))
    }

    func layoutStar(_ placement: ChatScreenOverlayPlacement) -> Bool {
        guard var current = star else { return false }
        let frame = placement.frame("tip", size: current.frame.size)
        guard frame != current.frame else { return false }
        current.frame = frame
        star = current
        return true
    }

    func showVideo(context: any AccountContextProtocol, source: VideoSource, placement: ChatScreenOverlayPlacement) -> ContainedViewLayoutTransition? {
        let message: Message
        let published: Bool
        switch source {
        case let .proccessing(value):
            message = value
            published = false
        case let .published(value):
            message = value
            published = true
        }
        let visible = transient?.value(of: "video")?.isTruthy == true
        guard let plan = layout?.request("videoOverlayCopy", [.bool(published), .bool(message.forwardInfo != nil), .bool(visible)]),
              let title = plan["title"], title != .null, let runtime = transientPolicy() else { return nil }

        metrics = placement.metrics
        let started = Date().timeIntervalSince1970
        let info = plan["info"].flatMap { $0 == .null ? nil : $0 }
        let action = plan["action"].flatMap { $0 == .null ? nil : $0 }
        if plan["hasThumbnail"]?.isTruthy == true {
            let item: LoomMediaImages.Item?
            if let file = message.media.first as? TelegramMediaFile {
                let thumbSize = NSSize(width: 30, height: 30)
                item = LoomMediaImages.Item(
                    media: file,
                    dimensions: file.dimensions?.size ?? thumbSize,
                    usesSharedCache: false,
                    arguments: { size, scale, options in
                        let corners = LoomImageOptions(topLeft: options.topLeft, topRight: options.topRight, bottomLeft: options.bottomLeft, bottomRight: options.bottomRight)
                        return TransformImageArguments(corners: corners, imageSize: file.dimensions?.size ?? size, boundingSize: size, scale: scale)
                    },
                    signal: { scale in
                        chatMessageVideo(account: context.account, fileReference: FileMediaReference.message(message: MessageReference(message), media: file), scale: scale)
                    }
                )
            } else {
                item = nil
            }
            setVideoThumbnail?(item)
            videoView = {
                if ((context.bindings.rootNavigation().controller as? LoomScreenController)?.pageSession as? ChatInterfaceController)?.chatInteraction.mode == .scheduled {
                    context.bindings.rootNavigation().back()
                }
                let controller = (context.bindings.rootNavigation().controller as? LoomScreenController)?.pageSession as? ChatInterfaceController
                controller?.chatInteraction.focusMessageId(message.id, .init(messageId: message.id, string: nil), .CenterEmpty)
            }
        } else {
            videoView = nil
            setVideoThumbnail?(nil)
        }
        let actionSize = ChatScreenText.size(action)
        let frame = placement.frame("video", size: ChatScreenText.size(title), info: info.map(ChatScreenText.size), action: action.map { _ in actionSize.width }, initial: true)
        let record: Value = .record([
            "published": .bool(published), "title": title, "info": info ?? .null, "action": action ?? .null,
            "aw": .double(Double(actionSize.width)), "ah": .double(Double(actionSize.height))
        ])
        runtime.handle("presentVideo", [.int(next()), record, ChatScreenLoomLayout.rectValue(frame),
                                        .bool(videoView != nil), .bool(plan["animated"]?.isTruthy == true),
                                        .double(started), .double(Date().timeIntervalSince1970)])
        return Self.transition(runtime.value(of: "videoMotion")?.asList ?? [])
    }

    func tapVideo() {
        transient?.handle("tapVideo")
    }

    func tapVideoAction() {
        transient?.handle("tapVideoAction")
    }

    func layoutTransient(_ placement: ChatScreenOverlayPlacement) -> Bool {
        guard let transient else { return false }
        func frame(_ kind: String, _ value: Value?, width: String, height: String) -> Value {
            guard case let .record(record)? = value, let w = record[width]?.asFiniteDouble,
                  let h = record[height]?.asFiniteDouble else { return .null }
            return ChatScreenLoomLayout.rectValue(placement.frame(kind, size: CGSize(width: w, height: h)))
        }
        let toastText: Value?
        if case let .record(toast)? = transient.value(of: "toast") { toastText = toast["text"] }
        else { toastText = nil }
        let toastFrame = frame("toast", toastText, width: "tw", height: "th")
        let videoFrame = frame("tip", transient.value(of: "video"), width: "w", height: "h")
        transient.handle("layout", [toastFrame, videoFrame])
        return transient.value(of: "layoutChanged")?.isTruthy == true
    }

    func values(motion: ChatInputRootGlassLoomHost.Motion) -> [Value] {
        let d: Value = .double(motion.isAnimated ? motion.duration : 0)
        let c: Value = .string(motion.curve)
        func overlay(_ key: String) -> Value {
            guard case var .record(record)? = transient?.value(of: key) else { return .list([]) }
            record["d"] = d
            record["c"] = c
            return .list([.record(record)])
        }
        let stars: [Value] = star.map { s in
            [Value.record(LoomRecord([
                "x": .double(Double(s.frame.minX)),
                "y": .double(Double(s.frame.minY)),
                "w": .double(Double(s.frame.width)),
                "h": .double(Double(s.frame.height)),
                "countdown": .int(s.countdown),
                "accent": s.accent,
                "title": s.title,
                "info": s.info,
                "undo": s.undo,
                "d": d,
                "c": c,
            ]))]
        } ?? []
        return [overlay("toast"), .list(stars), overlay("video")]
    }
}

private final class ChatScreenStarsLifetime: LoomRuntimeDelegate {
    private static let document = try? LoomScreenSource.bundled(id: "chat.screen.stars-lifetime", bundle: .module).bundledDocument()

    private let runtime: LoomRuntime
    private let finished: (Int, Bool) -> Void
    private var wakeObserver: PlatformObservation?

    init?(finished: @escaping (Int, Bool) -> Void) {
        guard let document = Self.document else { return nil }
        runtime = LoomRuntime(document: document, trust: .app)
        self.finished = finished
        runtime.delegate = self
    }

    deinit {
        wakeObserver?.cancel()
    }

    func present(countdown: Int, deadline: TimeInterval) {
        if wakeObserver == nil {
            wakeObserver = Platform.current.workspace.observe(.didWake) { [weak self] in
                self?.runtime.handle("wake", [.double(Date().timeIntervalSince1970)])
            }
        }
        _ = runtime.handle("present", [.int(countdown), .double(deadline), .double(Date().timeIntervalSince1970)])
    }

    func dismiss(undo: Bool) {
        _ = runtime.handle("dismiss", [.bool(undo)])
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        guard name == "finished", args.count == 2, let countdown = args[0].asInt else { return }
        finished(countdown, args[1].isTruthy)
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
}

extension ChatControllerView {
    func pushScreenOverlays(_ transition: ContainedViewLayoutTransition) {
        guard let screenOverlays, let chrome = screenHost.chrome else { return }
        chrome.update(overlays: screenOverlays, motion: .init(transition))
    }

    func selectorPlacement(in frame: NSRect, size: NSSize?, animated: Bool) -> (frame: NSRect, transition: ContainedViewLayoutTransition) {
        let dimensions = size.map { Value.list([.double(Double($0.width)), .double(Double($0.height))]) }
        let plan = screenLayout?.request("selector", [
            .double(Double(frame.width)), .double(Double(frame.maxY)), dimensions ?? .null, .bool(animated)
        ])
        let duration = plan?["duration"]?.asFiniteDouble ?? 0
        return (ChatScreenLoomLayout.rect(plan?["frame"]) ?? .zero, duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
    }

    func showChatThemeSelector(_ slot: LoomSplitSlot, animated: Bool) {
        themeSelectorSlot?.view.removeFromSuperview()
        themeSelectorSlot = slot
        screenHost.slots.mount(slot, slot: .overlay)
        let view = slot.view
        updateFrame(frame, transition: selectorPlacement(in: frame, size: view.frame.size, animated: animated).transition)
        syncHistoryInset(view.frame.height)
    }

    func hideChatThemeSelector(animated: Bool) {
        guard let view = themeSelectorSlot?.view else { return }
        themeSelectorSlot = nil
        let exit = selectorPlacement(in: frame, size: view.frame.size, animated: animated)
        updateFrame(frame, transition: exit.transition)
        syncHistoryInset(inputView.height(for: frame.width))
        if exit.transition.isAnimated {
            exit.transition.updateFrame(view: view, frame: screenHost.slots.frameInRoot(exit.frame), completion: { [weak view] _ in
                view?.removeFromSuperview()
            })
        } else {
            view.removeFromSuperview()
        }
    }

    var overlayPlacement: ChatScreenOverlayPlacement {
        ChatScreenOverlayPlacement(layout: screenLayout, width: frame.width, bar: ChatHeaderBubblesView.totalHeight, panels: headerHeight, overflow: navigationOverflow)
    }

    func forceCancelPendingStars() {
        screenOverlays?.removeStar()
    }

    func updateStars(context: any AccountContextProtocol, count: Int32, messageId: MessageId) {
        guard let screenOverlays else { return }
        let animated = screenOverlays.updateStars(messageId: messageId, count: count, placement: overlayPlacement, undo: {
            context.engine.messages.cancelPendingSendStarsReaction(id: messageId)
        })
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: screenOverlays.duration, curve: .easeOut) : .immediate
        pushScreenOverlays(transition)
        self.updateFrame(self.frame, transition: transition)
    }

    func showVideoProccessingTooltip(context: any AccountContextProtocol, source: ChatScreenOverlays.VideoSource) {
        guard let transition = screenOverlays?.showVideo(context: context, source: source, placement: overlayPlacement) else { return }
        pushScreenOverlays(transition)
        self.updateFrame(self.frame, transition: transition)
    }

    func showToaster(text: String, action: (() -> Void)? = nil, timeout: Double, animated: Bool) {
        screenOverlays?.showToast(text: text, action: action, timeout: timeout, placement: overlayPlacement, animated: animated)
    }

    func removeToaster(animated: Bool) {
        screenOverlays?.removeToast(animated: animated)
    }

    func mountOverlays(_ screen: ChatScreenLoomLayout.Frames, width: CGFloat, transition: ContainedViewLayoutTransition) {
        let placement = ChatScreenOverlayPlacement(layout: screenLayout, width: width, bar: screen.bar.height, panels: screen.panelHeight, overflow: screen.bar.minY)
        if let screenOverlays {
            let transientMoved = screenOverlays.layoutTransient(placement)
            let starMoved = screenOverlays.layoutStar(placement)
            if transientMoved || starMoved {
                pushScreenOverlays(transition)
            }
        }

        if let themeSelectorView = themeSelectorSlot?.view, let rect = screen.selector {
            transition.updateFrame(view: themeSelectorView, frame: screenHost.slots.frameInRoot(rect))
        }
    }
}
