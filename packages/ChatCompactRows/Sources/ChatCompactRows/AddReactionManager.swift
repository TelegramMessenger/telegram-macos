import LoomAppKit; import Colors; import FoundationUtils
import AppKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramMedia
import TelegramMediaResources
import InputDataUI
import SceneEffects
import TelegramContext
import InlineStickerLayer
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomUI

private final class ReactionsMediaControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }
    var followsAncestorTransforms: Bool { true }
}

public final class ContextAddReactionsListView: LoomMenuSizingAccessory {
    private final class PreviewInk {
        let layer: SimpleLayer
        let sticker: InlineStickerItemLayer
        let fileId: MediaId

        init(context: any AccountContextProtocol, reaction: ContextReaction, frame: CGRect, radius: CGFloat) {
            layer = SimpleLayer()
            layer.anchorPoint = .zero
            layer.frame = frame
            if let file = reaction.selectedAnimation {
                sticker = InlineStickerItemLayer(account: context.account, file: file, size: frame.size)
                fileId = file.fileId
            } else {
                sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                                 emoji: .init(fileId: reaction.fileId, file: nil, emoji: clown), size: frame.size)
                fileId = MediaId(namespace: Namespaces.Media.CloudFile, id: reaction.fileId)
            }
            sticker.isPlayable = false
            sticker.frame = frame.size.bounds
            layer.cornerRadius = radius
            layer.addSublayer(sticker)
        }

        func collect() -> StickerFrame? {
            guard layer.superlayer != nil, sticker.contents != nil else { return nil }
            return StickerFrame(fileId: fileId, layer: sticker)
        }
    }

    private final class ReactionInk: LoomHostedLayer {
        let layer: CALayer = SimpleLayer()
        private let preview: PreviewInk
        private let player: LottieLayerPlayer?
        private let context: any AccountContextProtocol
        private let reaction: ContextReaction
        private let event: (String, [Value]) -> Void
        private let downloads = DisposableSet()
        private let selectData = MetaDisposable()
        private let appearData = MetaDisposable()
        private let states = MetaDisposable()
        private let createdAt = Date().timeIntervalSince1970
        private var data: Data?
        private var key: String?
        private let itemKey: String

        init(context: any AccountContextProtocol, reaction: ContextReaction, itemKey: String, style: LoomRecord,
             event: @escaping (String, [Value]) -> Void) {
            self.itemKey = itemKey
            let rect = ContextAddReactionsListView.rect(style["frame"])
            let clip = style["clip"]?.asDouble ?? 0
            preview = PreviewInk(context: context, reaction: reaction, frame: rect, radius: clip)
            player = style["lottie"]?.isTruthy == true ? LottieLayerPlayer(frame: rect) : nil
            self.context = context
            self.reaction = reaction
            self.event = event

            layer.anchorPoint = .zero
            layer.masksToBounds = false
            layer.cornerRadius = style["radius"]?.asDouble ?? 0
            if case let .record(descriptor)? = style["effect"],
               let configuration = ChatLoomDrawnStarsReactionEffect.configuration(recipe: descriptor["recipe"]) {
                let effect = StarsButtonEffectLayer(configuration: configuration)
                effect.frame = ContextAddReactionsListView.rect(descriptor["frame"])
                effect.update(size: effect.frame.size)
                layer.addSublayer(effect.layer)
            }
            preview.layer.zPosition = 1
            layer.addSublayer(preview.layer)
            if let player {
                player.layer.zPosition = 2
                player.layer.cornerRadius = clip
                layer.addSublayer(player.layer)
            }

            for file in [reaction.selectedAnimation, reaction.appearAnimation].compactMap({ $0 }) {
                downloads.add(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .sticker,
                                                   reference: .standalone(resource: file.resource)).start())
            }
        }

        func beginPreload() {
            guard let player else { return }
            states.set(player.state.start(next: { [weak self] state in
                self?.event("clipState", [.string(String(describing: state))])
            }))
            let signal = reaction.selectAnimation(context) |> mapToSignal { [context] file in
                if let resource = file.resource as? LocalBundleResource, let path = resource.path {
                    return .single(MediaResourceData(path: path, offset: 0, size: 0, complete: true))
                }
                return context.account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: true)
            } |> filter { $0.complete } |> deliverOnMainQueue

            selectData.set(signal.start(next: { [weak self] resource in
                guard let self, let data = resource.read() else { return }
                self.data = data
                self.event("selectReady", [])
            }))
        }

        func requestAppearance() {
            guard let file = reaction.selectedAnimation else { return }
            let signal = context.account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: true)
                |> filter { $0.complete } |> take(1) |> deliverOnMainQueue
            appearData.set(signal.start(next: { [weak self] resource in
                guard let self, let data = resource.read() else { return }
                let age = Date().timeIntervalSince1970 - self.createdAt
                self.pendingAppearance = data
                self.event("appearReady", [.double(age)])
                self.pendingAppearance = nil
            }))
        }

        private var pendingAppearance: Data?

        func startAppearance() {
            if let pendingAppearance { apply(pendingAppearance, key: "appear", policy: .toEnd(from: 0)) }
        }

        func loadSelection() {
            if let data { apply(data, key: "select", policy: .framesCount(1)) }
        }

        func animateFromFirstFrame() {
            guard let animation = player?.animation else { return }
            player?.set(animation.withUpdatedPolicy(.once))
        }

        func replay() { player?.playAgain() }
        func spring() {
            guard let host = hostLoomView, host.handle("previewSpring", [.string(itemKey)]) else { return }
            host.mirrorKeyframes(of: "preview-spring-" + itemKey, onto: preview.layer)
        }

        private var hostLoomView: LoomView? {
            var current: CALayer? = layer
            while let candidate = current {
                if let view = (candidate.delegate as AnyObject?) as? LoomView { return view }
                current = candidate.superlayer
            }
            return nil
        }
        func removePreview(after interval: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak self] in
                self?.preview.layer.removeFromSuperlayer()
            }
        }

        var playback: Value {
            .record(["playing": .bool(player?.currentState == .playing),
                     "single": .bool(player?.animation?.playPolicy == .framesCount(1)),
                     "loaded": .bool(data != nil), "key": .string(key ?? "")])
        }

        private func apply(_ data: Data, key: String, policy: LottiePlayPolicy) {
            guard let player else { return }
            let animation = LottieAnimation(compressed: data,
                                            key: LottieAnimationEntryKey(key: .bundle("reaction_\(reaction.value)_\(key)"), size: player.layer.bounds.size),
                                            type: .lottie, cachePurpose: .none, playPolicy: policy, maximumFps: 60,
                                            runOnQueue: Queue())
            player.set(animation, reset: true, saveContext: true)
            self.key = key
        }

        func carryFrames() -> (lottie: StickerFrame?, preview: StickerFrame?) {
            let rendered: StickerFrame?
            if let player, let frame = player.frameLayer, frame.superlayer === player.layer, frame.contents != nil {
                rendered = StickerFrame(fileId: preview.fileId, layer: frame, playback: player)
            } else {
                rendered = nil
            }
            return (rendered, preview.collect())
        }

        func mount(in panel: LoomView?) { preview.sticker.superview = panel }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            player?.updateBackingScale(Int(scale))
        }

        deinit {
            downloads.dispose()
            selectData.dispose()
            appearData.dispose()
            states.dispose()
        }
    }

    private final class Cells: LoomRuntimeDelegate {
        let runtime: LoomRuntime
        var styles: [Value] = []
        var values: [Int: ReactionInk] = [:]
        var pendingAppear: Set<Int> = []

        let context: any AccountContextProtocol
        let list: [ContextReaction]
        let keys: [String]
        let state: [String: Value]
        weak var panel: LoomView?

        init(context: any AccountContextProtocol, list: [ContextReaction], compact: Bool = false) {
            self.context = context
            self.list = list
            keys = list.map { ContextAddReactionsListView.key($0.value) }
            let items: [Value] = list.map { reaction in
                var emoji = ""
                var alt = ""
                switch reaction {
                case let .builtin(value, _, _, _, _):
                    if case let .builtin(text) = value { emoji = text }
                case let .custom(_, _, file, _):
                    alt = file?.customEmojiText ?? ""
                case .stars:
                    break
                }
                let custom = if case .custom = reaction { true } else { false }
                return .record([
                    "custom": .bool(custom), "animated": .bool(reaction.selectedAnimation?.isAnimatedSticker == true),
                    "appearance": .bool(reaction.selectedAnimation != nil),
                    "key": .string(ContextAddReactionsListView.key(reaction.value)),
                    "selected": .bool(reaction.isSelected),
                    "stars": .bool(reaction.value == .stars),
                    "emoji": .string(emoji),
                    "alt": .string(alt),
                ])
            }
            var glass = false
            if #available(macOS 26.0, *), System.liquidGlass, System.liquidGlassAvailable {
                glass = true
            }
            state = [
                "items": .list(items),
                "glass": .bool(glass && !compact), "compact": .bool(compact),
                "plain": .bool(!System.blurEnabled),
                "lite": .bool(TelegramUtilsHooks.shared.isLite(.blur)),
                "canAddLarge": .bool(false),
            ]
            runtime = LoomRuntime(document: ContextAddReactionsListView.stripDocument, initialState: ["items": .list(items), "compact": .bool(compact), "liteEmoji": .bool(context.isLite(.emoji))], trust: .app)
            runtime.delegate = self
            runtime.handle("preparePlayers")
        }

        func configure(_ view: LoomView) {
            view.hostedLayerFilter = { $0.style.image.hasPrefix("reactions:item:") }
            view.backgroundToken = "clear"
            view.passesThroughUnpainted = true
            view.nativesFollowPaintOrder = true
            view.setAccessibilityElement(false)
        }

        func appearVisible(in view: LoomView) {
            for key in view.runtime.value(of: "seen")?.asList ?? [] {
                if let key = key.asString, let index = keys.firstIndex(of: key) { appear(index, lite: context.isLite(.emoji)) }
            }
        }

        func handle(_ name: String, key: String) {
            guard let index = keys.firstIndex(of: key) else { return }
            switch name {
            case "hover":
                if let ink = values[index] { runtime.handle("hoverPlayback", [.int(index), ink.playback, .bool(context.isLite(.emoji))]) }
            case "play": appear(index, lite: context.isLite(.emoji))
            case "quick": context.reactions.updateQuick(list[index].value)
            default: break
            }
        }

        var layers: LoomHostedLayerFactory {
            { [weak self] element in
                guard let self else { return nil }
                let name = element.style.image
                let cells = self
                guard name.hasPrefix("reactions:item:"),
                      let index = self.keys.firstIndex(of: String(name.dropFirst("reactions:item:".count))),
                      cells.styles.indices.contains(index), case let .record(style) = cells.styles[index] else { return nil }
                if let ink = cells.values[index] { return ink }
                let context = self.context
                let ink = ReactionInk(context: context, reaction: self.list[index], itemKey: self.keys[index], style: style) { [weak cells] name, arguments in
                    cells?.runtime.handle(name, [.int(index)] + arguments)
                }
                ink.mount(in: self.panel)
                cells.values[index] = ink
                ink.beginPreload()
                if cells.pendingAppear.remove(index) != nil {
                    DispatchQueue.main.async { [weak cells] in cells?.appear(index, lite: context.isLite(.emoji)) }
                }
                return ink
            }
        }

        func collect(in view: LoomView) -> [StickerFrame] {
            let available = list.indices.compactMap { index -> (index: Int, frames: (lottie: StickerFrame?, preview: StickerFrame?))? in
                guard let ink = values[index], let element = view.element(id: "reaction-" + keys[index]),
                      view.visibleRect.intersects(view.rect(of: element)) else { return nil }
                return (index, ink.carryFrames())
            }
            let candidates: [Value] = available.map { item in
                .record(["index": .int(item.index), "lottie": .bool(item.frames.lottie != nil), "preview": .bool(item.frames.preview != nil)])
            }
            runtime.handle("collectFrames", [.list(candidates)])
            guard let choices = runtime.value(of: "carryChoices")?.asList else { return [] }
            return zip(available, choices).compactMap { item, choice in
                switch choice.asString {
                case "lottie": return item.frames.lottie
                case "preview": return item.frames.preview
                default: return nil
                }
            }
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        func loomRuntimeWillScheduleActions(_: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            if name == "players" {
                styles = args.first?.asList ?? []
                return
            }
            guard let index = args.first?.asInt, let ink = values[index] else { return }
            switch name {
            case "preloadSelection":
                ink.loadSelection()
            case "requestAppearance":
                ink.requestAppearance()
            case "startAppearance":
                ink.startAppearance()
            case "continueSelection":
                ink.animateFromFirstFrame()
            case "replaySelection":
                ink.replay()
            case "previewSpring":
                ink.spring()
            case "removePreview":
                if let delay = args.dropFirst().first?.asDouble { ink.removePreview(after: delay) }
            default:
                break
            }
        }

        func appear(_ index: Int, lite: Bool) {
            guard values[index] != nil else {
                pendingAppear.insert(index)
                return
            }
            runtime.handle("visibleAppearance", [.int(index), .bool(lite)])
        }
    }

    private static func document(_ id: String) -> Document {
        if let document = try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument() { return document }
        assertionFailure("Missing \(id)")
        return Document(nodes: [Node(kind: .spacer)])
    }

    private static let panelDocument = document("chat.reactions.panel")
    private static let stripDocument = document("chat.reactions.strip")
    private static let sizing = LoomRuntime(document: stripDocument, trust: .app)
    private let screen: LoomEmbeddedScreen?
    private let cells: Cells
    private let usesGlass: Bool
    private var isAppearing = false
    public var prepareReveal: (() -> Void)?

    private weak var panelView: LoomView?
    private var frameObserver: NSObjectProtocol?

    public static func make(frame: NSRect, context: any AccountContextProtocol, list: [ContextReaction],
                            add: @escaping (MessageReaction.Reaction, Bool, NSRect?) -> Void,
                            addLarge: ((MessageReaction.Reaction, NSRect?) -> Void)? = nil, canSendReactions: @escaping () -> Bool = { true },
                            revealReactions: ((StickerFrameSource) -> Void)? = nil, prepareReveal: (() -> Void)? = nil,
                            presentation: TelegramPresentationTheme = theme, hasBubble: Bool = true,
                            aboveText: LoomAttributedText? = nil, message: Message? = nil, parentWindow: Window? = nil) -> LoomView {
        let view = LoomView(document: panelDocument, frame: frame, trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.usesAppKitAccessibility = true
        view.pointerTrackingRects = []
        view.layer?.masksToBounds = false
        let coordinator = ContextAddReactionsListView(view: view, context: context, list: list, add: add, addLarge: addLarge,
                                                      canSendReactions: canSendReactions, revealReactions: revealReactions, prepareReveal: prepareReveal,
                                                      presentation: presentation, hasBubble: hasBubble, aboveText: aboveText,
                                                      message: message, parentWindow: parentWindow)
        LoomMenuOptions.setCursorAppearance(coordinator, for: view) { coordinator.canAppearFromCursor ? coordinator.appearFromCursor : nil }
        return view
    }

    public static func owner(of responder: NSResponder) -> ContextAddReactionsListView? {
        guard let view = responder as? LoomView else { return nil }
        return LoomMenuOptions.cursorAppearance(for: view) as? ContextAddReactionsListView
    }

    public static func stickerFrameSource(for view: LoomView) -> StickerFrameSource? {
        owner(of: view)?.stickerFrameSource()
    }

    private func stickerFrameSource() -> StickerFrameSource? {
        guard let panelView else { return nil }
        let rowY = screen.flatMap { screen in screen.view.element(id: "showMore").map { screen.view.rect(of: $0).minY } }
        return StickerFrameSource(view: panelView, rowY: rowY, collect: { [weak self] in self?.collect() ?? [] },
                                  revealDidStart: { [weak self] in self?.revealDidStart() })
    }

    private init(view: LoomView, context: any AccountContextProtocol, list: [ContextReaction],
                 add: @escaping (MessageReaction.Reaction, Bool, NSRect?) -> Void,
                 addLarge: ((MessageReaction.Reaction, NSRect?) -> Void)?, canSendReactions: @escaping () -> Bool,
                 revealReactions: ((StickerFrameSource) -> Void)?, prepareReveal: (() -> Void)?, presentation: TelegramPresentationTheme,
                 hasBubble: Bool, aboveText: LoomAttributedText?, message: Message?, parentWindow: Window?) {
        panelView = view
        let frameRect = view.frame
        self.prepareReveal = prepareReveal
        let cells = Cells(context: context, list: list, compact: message != nil && LoomSkinHost.token("messageMenuLayout", screen: "chat.message.menu") == 1)
        cells.panel = view
        self.cells = cells
        self.usesGlass = cells.state["glass"]?.isTruthy == true
        var state = cells.state
        state.merge(Self.palette(presentation)) { _, new in new }
        state.merge([
            "size": .list([.double(Double(frameRect.width)), .double(Double(frameRect.height))]),
            "above": .double(Double(aboveText?.frame.height ?? 0)),
            "aboveWidth": .double(Double(aboveText?.frame.width ?? 0)),
            "dark": .bool(presentation.colors.isDark),
            "bubble": .bool(hasBubble),
            "behindWindow": .bool(hasBubble),
            "reveal": .bool(revealReactions != nil),
            "canAddLarge": .bool(addLarge != nil),
        ]) { _, new in new }
        let factory: LoomNativeControlFactory = { element, _ in
            let name = element.style.image
            if name == "reactions:above", let aboveText {
                return ReactionsMediaControl(view: aboveText)
            }
            return nil
        }
        let environment = (context as? LoomUIContextProviding)?.loomUI
        self.screen = environment.flatMap {
            LoomEmbeddedScreen(.bundled(id: "chat.reactions.bar", bundle: .module), environment: $0, account: context, frame: frameRect.size.bounds, state: state, media: factory, layers: cells.layers, automaticallyUpdatesAppearance: false, rendersInitially: false)
        }
        guard let screen else { return }
        if presentation !== theme { screen.presentationOverride = presentation }
        let panel = view
        let view = screen.view
        cells.configure(view)
        panel.addSubview(view)
        panel.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(forName: LoomView.frameDidChangeNotification, object: panel, queue: nil) { [weak self, weak panel] _ in
            guard let panel else { return }
            self?.updateLayout(size: panel.frame.size, transition: .immediate)
        }

        let getWindow: () -> Window = { parentWindow ?? context.window }
        let windowRect: (String) -> NSRect? = { [weak view] key in
            guard let view, let window = view.window, let element = view.element(id: "reaction-" + key) else { return nil }
            return getWindow().convertFromScreen(window.convertToScreen(view.convert(view.rect(of: element), to: nil)))
        }
        let reaction: (String) -> ContextReaction? = { key in
            cells.keys.firstIndex(of: key).map { list[$0] }
        }
        screen.externalScroll = { [weak screen] event in
            guard let screen else { return false }
            screen.handle("wheel", [.double(Double(event.deltaX)), .double(Double(event.deltaY))])
            return screen.view.runtime.value(of: "wheelConsumed")?.isTruthy == true
        }
        screen.onEvent = { [weak self] event, arguments in
            guard let self else { return }
            let key = arguments.first?.asString ?? ""
            switch event {
            case "add":
                if let value = reaction(key)?.value {
                    add(value, true, windowRect(key))
                }
            case "large":
                if let value = reaction(key)?.value {
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                    addLarge?(value, windowRect(key))
                    LoomMenuPresenter.closeAll()
                }
            case "hover", "play", "quick":
                cells.handle(event, key: key)
            case "stars":
                guard let message else { return }
                if canSendReactions(), let controller = LoomScreens.modal("stars.reaction", context: context, native: ["message": message]) {
                    LoomScreens.present(controller, for: getWindow())
                }
                LoomMenuPresenter.closeAll()
            case "prepareReveal":
                self.prepareReveal?()
            case "revealDown":
                LoomMenuPresenter.keepOpenOnNextMouseUp()
                self.prepareReveal?()
            case "expand":
                if let source = self.stickerFrameSource() { revealReactions?(source) }
            case "appeared":
                self.isAppearing = false
            default:
                break
            }
        }
        cells.appearVisible(in: view)
    }

    private static func palette(_ presentation: TelegramPresentationTheme) -> [String: Value] {
        let frost = presentation.colors.vibrant.blended(withFraction: 0.1, of: NSColor(0x000000)) ?? presentation.colors.vibrant
        let glow: [Value] = [NSColor(0xFFAC04).withAlphaComponent(0.28), NSColor(0xFFCA35).withAlphaComponent(0.14), NSColor(0xFFCA35).withAlphaComponent(0)].map {
            .string(LoomContextMenuRecords.hex(presentation.contentFilter.apply($0)))
        }
        return [
            "starsGlow": .list(glow),
            "glassTint": .string(presentation.colors.glassTintColor.map(LoomContextMenuRecords.hex) ?? ""),
            "frostColor": .string(LoomContextMenuRecords.hex(frost)),
        ]
    }

    deinit {
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
    }

    private static func key(_ value: MessageReaction.Reaction) -> String {
        switch value {
        case let .builtin(emoji): return "b" + emoji
        case let .custom(fileId): return "c\(fileId)"
        case .stars: return "stars"
        }
    }

    public func revealDidStart() {
        guard let screen, let superview = panelView?.superview else { return }
        let view = screen.view
        let frame = view.convert(view.bounds, to: superview)
        view.removeFromSuperview()
        view.frame = frame
        superview.addSubview(view)
        screen.handle("retire")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak view] in
            view?.removeFromSuperview()
        }
    }

    public func collect() -> [StickerFrame] {
        guard let view = screen?.view else { return [] }
        return cells.collect(in: view)
    }

    public func invokeFirst() { screen?.handle("invokeFirst") }
    public func panelWidth(for menuWidth: @autoclosure () -> CGFloat) -> CGFloat? {
        guard cells.state["compact"]?.isTruthy == true else { return nil }
        screen?.handle("measureMenu", [.double(Double(menuWidth()))])
        return screen?.view.runtime.value(of: "panelWidth")?.asDouble.map { CGFloat($0) }
    }

    public func updateLayout(size: NSSize, transition _: ContainedViewLayoutTransition) {
        guard let screen else { return }
        let view = screen.view
        if !isAppearing, view.superview === panelView {
            view.frame = size.bounds
        }
        let value: Value = .list([.double(Double(size.width)), .double(Double(size.height))])
        if view.runtime.value(of: "size") != value {
            view.runtime.set("size", value)
            view.updateNow()
        }
    }

    public static func premiumHint(_ markdown: String, width: CGFloat, compact: Bool = false, presentation: TelegramPresentationTheme = theme, openPremium: @escaping () -> Void) -> LoomAttributedText {
        let color = compact ? presentation.colors.grayText : presentation.colors.darkGrayText.withAlphaComponent(0.8)
        let link = presentation.colors.link.withAlphaComponent(0.8)
        let attributed = LoomCoreTextBackend.Label.markdown(markdown, font: .normal(compact ? .small : .text), boldFont: .medium(compact ? .small : .text), color: color, linkColor: link)
        let hint = LoomAttributedText(frame: .zero, alignment: .center, usesNativeFontSmoothing: true)
        hint.update(attributed, width: width - (compact ? 55 : 24), lineLimit: compact ? 4 : 2)
        hint.onLink = { _ in openPremium() }
        return hint
    }

    public static func width(for count: Int, maxCount: Int = .max, allowToAll: Bool = true) -> CGFloat {
        sizing.handle("widthFor", [.int(count), maxCount == .max ? .null : .int(maxCount), .bool(allowToAll)])
        return sizing.value(of: "outputWidth")?.asDouble ?? 0
    }

    private static func rect(_ value: Value?) -> CGRect {
        guard let parts = value?.asList, parts.count == 4 else { return .zero }
        return CGRect(x: parts[0].asDouble ?? 0, y: parts[1].asDouble ?? 0, width: parts[2].asDouble ?? 0, height: parts[3].asDouble ?? 0)
    }

    public var canAppearFromCursor: Bool {
        return usesGlass && screen?.view.runtime.value(of: "bubble")?.isTruthy == true && !TelegramUtilsHooks.shared.isLite(.animations)
    }

    public func appearFromCursor(_ point: NSPoint) {
        guard usesGlass, let screen, let frame = panelView?.frame else { return }
        isAppearing = true
        let view = screen.view
        view.frame = NSMakeRect(0, 0, frame.width, frame.height + LoomMenuPresenter.topPanelOverlap)
        screen.handle("appearFrom", [.double(Double(point.x)), .double(Double(point.y))])
    }
}

extension ContextAddReactionsListView {
    public static let hostedStripId = "chat.reactions.strip.hosted"

    public static func registerHostedStrip() {
        LoomScreenRegistry.registerScreen(hostedStripId, source: .bundled(id: "chat.reactions.bar", bundle: .module), requiresAccount: true) { _, arguments in
            let stride: [String: Value] = ["cellStride": .double(Double(ContextAddReactionsListView.width(for: 1, maxCount: 1, allowToAll: false)))]
            guard let context = arguments.context, let list = arguments.native("reactions", as: [ContextReaction].self) else {
                return LoomScreenConfiguration(meta: stride)
            }
            let strip = HostedStrip(context: context, list: list,
                                    report: arguments.native("onEvent", as: ((String, [Value]) -> Void).self) ?? { _, _ in },
                                    reveal: arguments.native("revealSource", as: ((StickerFrameSource) -> Void).self))
            return LoomScreenConfiguration(account: context, state: strip.cells.state, layers: strip.cells.layers, meta: stride, configureView: { strip.attach($0) })
        }
    }

    private final class HostedStrip {
        let cells: Cells
        let report: (String, [Value]) -> Void
        let reveal: ((StickerFrameSource) -> Void)?
        weak var view: LoomView?

        init(context: any AccountContextProtocol, list: [ContextReaction], report: @escaping (String, [Value]) -> Void, reveal: ((StickerFrameSource) -> Void)?) {
            cells = Cells(context: context, list: list)
            self.report = report
            self.reveal = reveal
        }

        func attach(_ view: LoomView) {
            self.view = view
            cells.panel = view
            for ink in cells.values.values { ink.mount(in: view) }
            let presentation = view.runtime.value(of: "dark")?.isTruthy == true ? TelegramThemeHooks.shared.darkAppearance() : theme
            for (key, value) in ContextAddReactionsListView.palette(presentation) { view.runtime.set(key, value) }
            cells.configure(view)
            view.runtime.set("behindWindow", view.runtime.value(of: "bubble") ?? .bool(false))
            view.acceptsFocus = false
            view.structuralAnimation = 0
            view.shouldScroll = { [weak view] event in
                guard let view else { return true }
                view.handle("wheel", [.double(Double(event.deltaX)), .double(Double(event.deltaY))])
                return view.runtime.value(of: "wheelConsumed")?.isTruthy != true
            }
            view.onEmit = { [weak self] name, arguments in self?.event(name, arguments) }
            view.handle("appear")
            cells.appearVisible(in: view)
        }

        private func windowRect(_ key: String) -> Value {
            guard let view, view.window != nil, let element = view.element(id: "reaction-" + key) else { return .null }
            let rect = view.convert(view.rect(of: element), to: nil)
            return .list([rect.minX, rect.minY, rect.width, rect.height].map { .double(Double($0)) })
        }

        private func raw(_ value: MessageReaction.Reaction) -> Value {
            switch value {
            case let .builtin(emoji): return .record(["emoji": .string(emoji)])
            case let .custom(fileId): return .record(["fileId": .string(String(fileId))])
            case .stars: return .record(["stars": .bool(true)])
            }
        }

        private func event(_ name: String, _ arguments: [Value]) {
            let key = arguments.first?.asString ?? ""
            switch name {
            case "add":
                if let index = cells.keys.firstIndex(of: key) { report("add", [raw(cells.list[index].value), windowRect(key)]) }
            case "hover", "play", "quick":
                cells.handle(name, key: key)
            case "expand":
                if let view, let source = stickerFrameSource(view) { reveal?(source) }
                report("expand", [])
            default:
                break
            }
        }

        private func stickerFrameSource(_ view: LoomView) -> StickerFrameSource? {
            let rowY = view.element(id: "showMore").map { view.rect(of: $0).minY }
            return StickerFrameSource(view: view, rowY: rowY, collect: { [weak self] in self?.collect() ?? [] },
                                      revealDidStart: { [weak self] in self?.revealDidStart() })
        }

        private func revealDidStart() {
            guard let view else { return }
            view.handle("retire")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak view] in
                view?.isHidden = true
            }
        }

        private func collect() -> [StickerFrame] {
            guard let view else { return [] }
            return cells.collect(in: view)
        }
    }
}
