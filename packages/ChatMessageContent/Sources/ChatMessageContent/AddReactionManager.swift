import Foundation; import PlatformServices; import Colors; import FoundationUtils
import TelegramCore
import TelegramMedia
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import LoomApp; import LoomTelegram
import LoomUI

public final class ContextAddReactionsListView: LoomMenuSizingAccessory {
    fileprivate final class Cells {
        let context: any AccountContextProtocol
        let list: [ContextReaction]
        let keys: [String]
        let state: [String: Value]
        private let frames: [EmojiFrameRegistration?]
        weak var panel: (any LoomPageView)?

        init(context: any AccountContextProtocol, list: [ContextReaction], compact: Bool = false) {
            self.context = context
            self.list = list
            keys = list.map { ContextAddReactionsListView.key($0.value) }
            let frames = list.map { reaction in
                let file = reaction.selectedAnimation
                return EmojiFrames.register(fileId: file?.fileId.id ?? reaction.fileId, file: file,
                                            context: context, textColor: theme.colors.accent)
            }
            self.frames = frames
            let items: [Value] = zip(list, frames).map { reaction, frame in
                let custom = if case .custom = reaction { true } else { false }
                let emoji = if case let .builtin(value) = reaction.value { value } else { "" }
                return .record([
                    "custom": .bool(custom), "animated": .bool(frame?.kind == .lottie),
                    "key": .string(ContextAddReactionsListView.key(reaction.value)),
                    "selected": .bool(reaction.isSelected),
                    "stars": .bool(reaction.value == .stars),
                    "emoji": .string(emoji), "alt": .string(custom ? reaction.file?.customEmojiText ?? "" : ""),
                    "frameKey": frame.map { .string($0.themedKey) } ?? .null,
                    "ink": frame?.tint.map { .string($0.loomSRGBHex) } ?? .null,
                ])
            }
            let glass = if #available(macOS 26.0, *) { System.liquidGlass && System.liquidGlassAvailable } else { false }
            state = [
                "items": .list(items),
                "glass": .bool(glass && !compact), "compact": .bool(compact),
                "plain": .bool(!System.blurEnabled),
                "lite": .bool(isLite(.blur)), "liteEmoji": .bool(context.isLite(.emoji)),
                "canAddLarge": .bool(false),
            ]
        }

        func configure(_ view: any LoomPageView) {
            view.backgroundToken = "clear"
            view.passesThroughUnpainted = true
            view.setAccessibilityElement(false)
        }

        func setQuick(_ key: String) {
            if let index = keys.firstIndex(of: key) { context.reactions.updateQuick(list[index].value) }
        }

        func collect(in view: any LoomPageView, keys: Value?) -> [StickerFrame] {
            guard let window = view.window, let keys = keys?.asList else { return [] }
            return keys.compactMap { value in
                guard let key = value.asString, let index = self.keys.firstIndex(of: key), let rect = view.pageRect(id: "reaction-frame-" + key),
                      view.visibleRect.intersects(rect), let image = view.snapshot(id: "reaction-frame-" + key, scale: nil) else { return nil }
                let fileId = list[index].selectedAnimation?.fileId ?? EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: list[index].fileId)
                return StickerFrame(fileId: fileId, image: image,
                                    screenFrame: window.convertToScreen(view.convert(rect, to: nil)))
            }
        }
    }

    private static func document(_ id: String) -> Document {
        if let document = try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument() { return document }
        assertionFailure("Missing \(id)")
        return Document()
    }

    private static let panelDocument = document("chat.reactions.panel")
    private static let stripDocument = document("chat.reactions.strip")
    private static let sizing = Rules(document: stripDocument, trust: .app)
    private let screen: LoomEmbeddedScreen?
    private let cells: Cells
    private let usesGlass: Bool
    private var isAppearing = false
    public var prepareReveal: (() -> Void)?

    public static func make(frame: NSRect, context: any AccountContextProtocol, list: [ContextReaction],
                            add: @escaping (MessageReaction.Reaction, Bool, NSRect?) -> Void,
                            addLarge: ((MessageReaction.Reaction, NSRect?) -> Void)? = nil, canSendReactions: @escaping () -> Bool = { true },
                            revealReactions: ((StickerFrameSource) -> Void)? = nil, prepareReveal: (() -> Void)? = nil,
                            presentation: TelegramPresentationTheme = theme, hasBubble: Bool = true,
                            aboveText: LoomAttributedText? = nil, message: EngineMessage? = nil, parentWindow: PlatformWindow? = nil) -> LoomApplicationPage {
        let page = LoomApplicationPage(id: "chat.reactions.panel", document: panelDocument, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: frame, trust: .app)
        let view = page.platformView!
        (view.backgroundToken, view.acceptsFocus, view.usesAppKitAccessibility, view.pointerTrackingRects) = ("clear", false, true, [])
        view.layer?.masksToBounds = false
        let coordinator = ContextAddReactionsListView(view: view, context: context, list: list, add: add, addLarge: addLarge,
                                                      canSendReactions: canSendReactions, revealReactions: revealReactions, prepareReveal: prepareReveal,
                                                      presentation: presentation, hasBubble: hasBubble, aboveText: aboveText,
                                                      message: message, parentWindow: parentWindow)
        LoomMenuOptions.setCursorAppearance(coordinator, for: view) { coordinator.canAppearFromCursor ? coordinator.appearFromCursor : nil }
        view.updateNow()
        return page
    }

    public static func owner(of responder: AnyObject) -> ContextAddReactionsListView? {
        guard let view = responder as? any LoomPageView else { return nil }
        return LoomMenuOptions.cursorAppearance(for: view) as? ContextAddReactionsListView
    }

    public static func stickerFrameSource(for view: any LoomPageView) -> StickerFrameSource? {
        owner(of: view)?.stickerFrameSource()
    }

    private func stickerFrameSource() -> StickerFrameSource? {
        guard let panelView = cells.panel else { return nil }
        let rowY = screen?.platformView.pageRect(id: "showMore")?.minY
        return StickerFrameSource(view: panelView, rowY: rowY, collect: { [weak self] in self?.collect() ?? [] },
                                  revealDidStart: { [weak self] in self?.revealDidStart() })
    }

    private init(view: any LoomPageView, context: any AccountContextProtocol, list: [ContextReaction],
                 add: @escaping (MessageReaction.Reaction, Bool, NSRect?) -> Void,
                 addLarge: ((MessageReaction.Reaction, NSRect?) -> Void)?, canSendReactions: @escaping () -> Bool,
                 revealReactions: ((StickerFrameSource) -> Void)?, prepareReveal: (() -> Void)?, presentation: TelegramPresentationTheme,
                 hasBubble: Bool, aboveText: LoomAttributedText?, message: EngineMessage?, parentWindow: PlatformWindow?) {
        let frameRect = view.frame
        self.prepareReveal = prepareReveal
        let cells = Cells(context: context, list: list, compact: message != nil && LoomSkinHost.token("messageMenuLayout", screen: "chat.message.menu") == 1)
        cells.panel = view
        self.cells = cells
        self.usesGlass = cells.state["glass"]?.isTruthy == true
        var state = cells.state
        state.merge(Self.palette(presentation)) { _, new in new }
        let aboveSize = aboveText?.frame.size ?? .zero
        let shown: [String: Value] = [
            "size": .list([.double(Double(frameRect.width)), .double(Double(frameRect.height))]),
            "above": .double(Double(aboveSize.height)),
            "aboveWidth": .double(Double(aboveSize.width)),
            "dark": .bool(presentation.colors.isDark),
            "bubble": .bool(hasBubble),
            "behindWindow": .bool(hasBubble),
            "reveal": .bool(revealReactions != nil),
            "canAddLarge": .bool(addLarge != nil),
        ]
        state.merge(shown) { _, new in new }
        let factory: LoomNativeControlFactory = { element, _ in
            let name = element.style.image
            if name == "reactions:above", let aboveText {
                return LoomHostedControl(aboveText, opacity: true, motion: true, transforms: true)
            }
            return nil
        }
        let environment = (context as? LoomUIContextProviding)?.loomUI
        self.screen = environment.flatMap {
            LoomEmbeddedScreen(.bundled(id: "chat.reactions.bar", bundle: .module), environment: $0, account: context, frame: frameRect.size.bounds, state: state, media: factory, automaticallyUpdatesAppearance: false, rendersInitially: false)
        }
        guard let screen else { return }
        if presentation !== theme { screen.presentationOverride = presentation }
        let panel = view
        let view = screen.platformView
        cells.configure(view)
        panel.addSubview(view)
        panel.onFrameSizeChange = { [weak self, weak screen] _, size in
            guard let self, let screen else { return }
            let view = screen.platformView
            if !self.isAppearing, view.superview === self.cells.panel {
                view.frame = size.bounds
            }
            screen.set("size", .list([.double(Double(size.width)), .double(Double(size.height))]))
            view.updateNow()
        }

        let getWindow: () -> PlatformWindow = { parentWindow ?? context.window }
        let windowRect: (String) -> NSRect? = { [weak view] key in
            guard let view, let window = view.window, let rect = view.pageRect(id: "reaction-" + key) else { return nil }
            return getWindow().convertFromScreen(window.convertToScreen(view.convert(rect, to: nil)))
        }
        screen.externalScroll = { [weak screen] event in
            guard let screen else { return false }
            screen.handle("wheel", [.double(Double(event.deltaX)), .double(Double(event.deltaY))])
            return screen.slotValue("wheelConsumed")?.isTruthy == true
        }
        screen.onEvent = { [weak self] event, arguments in
            guard let self else { return }
            let key = arguments.first?.asString ?? ""
            switch event {
            case "add", "large":
                guard let index = cells.keys.firstIndex(of: key) else { return }
                if event == "add" {
                    add(list[index].value, true, windowRect(key))
                } else {
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                    addLarge?(list[index].value, windowRect(key))
                    LoomMenuPresenter.closeAll()
                }
            case "quick":
                cells.setQuick(key)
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
    }

    fileprivate static func palette(_ presentation: TelegramPresentationTheme) -> [String: Value] {
        let frost = presentation.colors.vibrant.blended(withFraction: 0.1, of: PlatformColor(0x000000))
        let glow: [Value] = [PlatformColor(0xFFAC04).withAlphaComponent(0.28), PlatformColor(0xFFCA35).withAlphaComponent(0.14), PlatformColor(0xFFCA35).withAlphaComponent(0)].map {
            .string(LoomColorHex.clampedSRGB(presentation.contentFilter.apply($0)))
        }
        return [
            "starsGlow": .list(glow),
            "glassTint": .string(presentation.colors.glassTintColor.map { LoomColorHex.clampedSRGB($0) } ?? ""),
            "frostColor": .string(LoomColorHex.clampedSRGB(frost)),
        ]
    }

    private static func key(_ value: MessageReaction.Reaction) -> String {
        switch value {
        case let .builtin(emoji): return "b" + emoji
        case let .custom(fileId): return "c\(fileId)"
        case .stars: return "stars"
        }
    }

    public func revealDidStart() {
        guard let screen, let superview = cells.panel?.superview else { return }
        let view = screen.platformView
        let frame = view.convert(view.bounds, to: superview)
        view.removeFromSuperview()
        view.frame = frame
        superview.addSubview(view)
        screen.handle("retire")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { screen.platformView.removeFromSuperview() }
    }

    public func collect() -> [StickerFrame] {
        guard let screen, screen.handle("collectFrames") else { return [] }
        return cells.collect(in: screen.platformView, keys: screen.slotValue("carryKeys"))
    }

    public func invokeFirst() { screen?.handle("invokeFirst") }
    public func panelWidth(for menuWidth: @autoclosure () -> CGFloat) -> CGFloat? {
        guard cells.state["compact"]?.isTruthy == true else { return nil }
        screen?.handle("measureMenu", [.double(Double(menuWidth()))])
        return screen?.slotValue("panelWidth")?.asDouble.map { CGFloat($0) }
    }

    public static func messageEffectsPanel(context: any AccountContextProtocol, effects: [AvailableMessageEffects.MessageEffect], selected: Int64?,
                                           title: String, presentation: TelegramPresentationTheme = theme, openPremium: @escaping () -> Void,
                                           reveal: @escaping (StickerFrameSource) -> Void, update: @escaping (Int64, CGRect?) -> Void) -> PlatformWindow {
        let limit = 7
        let hint = premiumHint(title, width: width(for: limit, maxCount: limit), presentation: presentation, openPremium: openPremium)
        let barWidth = max(width(for: effects.count, maxCount: limit), hint.frame.width + 24)
        let frame = CGRect(x: 0, y: 0, width: barWidth + 20, height: 64 + hint.frame.height)
        let items: [ContextReaction] = effects.prefix(limit).map { effect in
            let id = effect.effectSticker.fileId.id
            return .custom(value: .custom(id), fileId: id, effect.effectSticker._parse(), isSelected: selected == id)
        }
        let page = make(frame: frame, context: context, list: items, add: { value, _, rect in
            if case let .custom(id) = value { update(id, rect) }
        }, revealReactions: reveal, aboveText: hint), view = page.platformView!
        let panel = Hosts.current.popupPanel(frame, holding: page)
        panel.contentHost?.attachSlot(view, below: nil)
        view.autoresizingMask = [.width, .height]
        return panel
    }

    public static func premiumHint(_ markdown: String, width: CGFloat, compact: Bool = false, presentation: TelegramPresentationTheme = theme, openPremium: @escaping () -> Void) -> LoomAttributedText {
        let color = compact ? presentation.colors.grayText : presentation.colors.darkGrayText.withAlphaComponent(0.8)
        let link = presentation.colors.link.withAlphaComponent(0.8)
        let attributed = LoomCoreTextBackend.Label.markdown(markdown, font: .normal(compact ? .small : .text), boldFont: .medium(compact ? .small : .text), color: color.cgColor, linkColor: link.cgColor)
        let hint = LoomAttributedText(frame: .zero, alignment: .center, usesNativeFontSmoothing: true)
        hint.update(attributed, width: width - (compact ? 55 : 24), lineLimit: compact ? 4 : 2)
        hint.onLink = { _ in openPremium() }
        return hint
    }

    public static func width(for count: Int, maxCount: Int = .max, allowToAll: Bool = true) -> CGFloat {
        sizing.run("widthFor", [.int(count), maxCount == .max ? .null : .int(maxCount), .bool(allowToAll)], reading: "outputWidth")?.asDouble ?? 0
    }

    public var canAppearFromCursor: Bool {
        return usesGlass && screen?.slotValue("bubble")?.isTruthy == true && !isLite(.animations)
    }

    public func appearFromCursor(_ point: NSPoint) {
        guard usesGlass, let screen, let frame = cells.panel?.frame else { return }
        isAppearing = true
        screen.platformView.frame = NSMakeRect(0, 0, frame.width, frame.height + LoomMenuPresenter.topPanelOverlap)
        screen.handle("appearFrom", [.double(Double(point.x)), .double(Double(point.y))])
    }
}

final class HostedReactionStrip: LoomBoundLibrary {
    private let cells: ContextAddReactionsListView.Cells
    private let report: (String, [Value]) -> Void
    private let reveal: ((StickerFrameSource) -> Void)?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let list: [ContextReaction] = arguments.native("reactions") else { return nil }
        cells = ContextAddReactionsListView.Cells(context: context, list: list)
        report = arguments.native("onEvent") ?? { _, _ in }
        reveal = arguments.native("revealSource")
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(cells.state) { current, _ in current }
        screen.configureView = attach
    }

    private func attach(_ view: any LoomPageView) {
        cells.panel = view
        let presentation = view.value(of: "dark")?.isTruthy == true ? darkAppearance : theme
        for (key, value) in ContextAddReactionsListView.palette(presentation) { view.set(key, value) }
        cells.configure(view)
        view.set("behindWindow", view.value(of: "bubble") ?? .bool(false))
        view.acceptsFocus = false
        view.structuralAnimation = 0
        view.shouldScroll = { [weak view] event in
            guard let view else { return true }
            view.dispatch("wheel", [.double(Double(event.deltaX)), .double(Double(event.deltaY))])
            return view.value(of: "wheelConsumed")?.isTruthy != true
        }
        view.onEmit = { [weak self] name, arguments in self?.event(name, arguments) }
        view.dispatch("appear")
    }

    private func windowRect(_ key: String) -> Value {
        guard let view = cells.panel, view.window != nil, let frame = view.pageRect(id: "reaction-" + key) else { return .null }
        let rect = view.convert(frame, to: nil)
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
        case "quick":
            cells.setQuick(key)
        case "expand":
            if let view = cells.panel, let source = stickerFrameSource(view) { reveal?(source) }
            report("expand", [])
        default:
            break
        }
    }

    private func stickerFrameSource(_ view: any LoomPageView) -> StickerFrameSource? {
        let rowY = view.pageRect(id: "showMore")?.minY
        return StickerFrameSource(view: view, rowY: rowY, collect: { [weak self] in self?.collect() ?? [] },
                                  revealDidStart: { [weak self] in self?.revealDidStart() })
    }

    private func revealDidStart() {
        guard let view = cells.panel else { return }
        view.dispatch("retire")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak view] in
            view?.isHidden = true
        }
    }

    private func collect() -> [StickerFrame] {
        guard let view = cells.panel, view.dispatch("collectFrames") else { return [] }
        return cells.collect(in: view, keys: view.value(of: "carryKeys"))
    }
}
