import InputView
import Foundation
import ChatPermissions
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import TelegramCore

import InAppSettings
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import ChatModeTypes
import InputDataUI
import LoomApp
import LoomTelegram
import LoomUI

public enum EntertainmentStickerDrag {
    case moved(CGPoint)
    case ended(CGPoint)
}

public enum EntertainmentDragItem {
    case file(TelegramMediaFile)
    case emoji(String)
}

public final class EntertainmentInteractions {
    func bindPicker(_ page: LoomScreenController, close: Bool = false) {
        let pick: (TelegramMediaFile, Bool) -> Void = { [weak page] file, premium in
            guard let page else { return }
            page.onResult?(["file": .string(page.stickerFiles.register(file)), "premium": .bool(premium)])
            if close { page.closePopover() }
        }
        sendEmoji = { [weak page] text, _ in page?.onResult?(.string(text)) }
        sendSticker = { file, _, _, _ in pick(file, false) }
        sendGIF = { file, _, _ in pick(file, false) }
        sendAnimatedEmoji = { item, _, _, _, _ in pick(item.file._parse(), false) }
        showStickerPremium = { file, _ in pick(file, true) }
    }
    public var sendEmoji: (String, CGRect?) -> Void = { _, _ in }
    public var sendAnimatedEmoji: (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, CGRect?) -> Void = { _, _, _, _, _ in }
    var sendLargeReaction: ((StickerPackItem, CGRect?) -> Void)?
    public var sendSticker: (TelegramMediaFile, Bool, Bool, EngineItemCollectionId?) -> Void = { _, _, _, _ in }
    public var sendGIF: (TelegramMediaFile, Bool, Bool) -> Void = { _, _, _ in }
    public var dragItem: ((EntertainmentDragItem, LoomPixelImage?, EntertainmentStickerDrag) -> Void)?
    var close: () -> Void = {}
    public var showStickerPremium: (TelegramMediaFile, LoomHost) -> Void = { _, _ in }

    public init(_ _: EntertainmentState, peerId _: EnginePeer.Id) {}
}

private let entertainmentTabsAreaHeight: CGFloat = EntertainmentPanel.geometry()?.tabsHeight ?? 0

public enum EntertainmentViewControllerMode: String {
    case common
    case selectAvatar
    case stories
    case intro
}

public final class EntertainmentPanel: LoomScreenLibrary, ChatEntertainmentPanel {
    private let context: any AccountContextProtocol
    private var window: HandlerWindow? { panelScreen?.window }
    private let pageReady = MetaDisposable()

    public static func binding(_ host: AnyObject?) -> EntertainmentPanel? {
        (host as? LoomScreenController)?.host()
    }

    private let languageDisposable:MetaDisposable = MetaDisposable()

    public private(set) weak var chatInteraction: (any ChatInteractionProtocol)?
    public private(set) var interactions:EntertainmentInteractions?
    
    private struct PanelSection {
        let state: EntertainmentState
        let controller: LoomScreenController
    }

    private let sections: [PanelSection]
    public var pages: [LoomScreenController?] { sections.map(\.controller) }
    private let plan: EntertainmentPanel.TabPlan
    private var selectedIndex: Int
    private var pageControls: [Int: EntertainmentHostedPageControl] = [:]
    private var pendingIndex: Int?
    private let pendingDisposable = MetaDisposable()
    private var pagerWheelRejected = false

    private let preparationDisposable = MetaDisposable()
    private var premiumPreview: StickerPreviewFrames?
    private var premiumShown = false
    private weak var panelScreen: LoomScreenController?
    private var willAppearFloating: (() -> Void)?
    private var glassSettingObserver: NSObjectProtocol?
    public typealias Mode = EntertainmentViewControllerMode
    
    private let emojiPanel = EmojiesPanel()
    private let mediaChat = StickersPanelChat()
    
    private var selectedController: LoomScreenController {
        return sections[selectedIndex].controller
    }

    private var selectedTab: EntertainmentState? {
        guard sections.indices.contains(selectedIndex) else { return nil }
        return sections[selectedIndex].state
    }

    private func index(of state: EntertainmentState) -> Int? {
        sections.firstIndex { $0.state == state }
    }

    public func prepareForPresentation() {
        guard let panelScreen else { return }
        if panelScreen.isLoaded() {
            selectedController.platformView?.dispatch("prepare", [])
            warmShellMaterial()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak panelScreen] in
            guard let self, let panelScreen, !panelScreen.isLoaded() else { return }
            let size = EntertainmentPanel.geometry(windowHeight: self.context.window.frame.height)?.size ?? .zero
            panelScreen.loadViewIfNeeded(size.bounds)
            self.warmShellMaterial()
            self.preparationDisposable.set((panelScreen.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak panelScreen] _ in
                guard let panelScreen, panelScreen.view.window == nil, panelScreen.popover == nil else { return }
                panelScreen.viewWillDisappear(false)
                panelScreen.viewDidDisappear(false)
            }))
        }
    }

    public func update(with chatInteraction: any ChatInteractionProtocol) -> Void {
        self.chatInteraction = chatInteraction
        
        let interactions = EntertainmentInteractions(DeviceSettings.entertainmentState, peerId: chatInteraction.peerId)

        interactions.close = { [weak self] in
            self?.panelScreen?.closePopover()
        }
        interactions.sendSticker = { [weak self] file, silent, scheduled, collectionId in
            self?.sendPickerFile(file, silent: silent, scheduled: scheduled, collectionId: collectionId, tab: .stickers)
        }
        interactions.sendGIF = { [weak self] file, silent, scheduled in
            self?.sendPickerFile(file, silent: silent, scheduled: scheduled, collectionId: nil, tab: .gifs)
        }
        interactions.sendEmoji = { [weak self] emoji, _ in
            guard let self, self.canSend(.banSendText) else { return }
            self.chatInteraction?.appendAttributedText(Updated_ChatTextInputState(string: emoji))
        }
        interactions.sendAnimatedEmoji = { [weak self] sticker, _, info, _, _ in
            guard let self, self.canSend(.banSendText) else { return }
            let file = sticker.file._parse()
            let text = (file.customEmojiText ?? file.stickerText ?? "😀").normalizedEmoji
            self.chatInteraction?.appendAttributedText(.animated(file, text: text, info: info?.id))
        }

        interactions.showStickerPremium = { [weak self] file, _ in
            guard let self else { return }
            self.previewPremium(file)
        }
        self.interactions = interactions
        
        emojiPanel.update(with: interactions, chatInteraction: chatInteraction)
        mediaChat.update(interactions: interactions, chatInteraction: chatInteraction)
        let isSelfChat = Value.bool(chatInteraction.peerId == context.peerId)
        for section in sections where section.state != .emoji { section.controller.set("isSelfChat", isSelfChat) }
        if let index = index(of: .gifs) { sections[index].controller.handle("chatUpdated") }
    }

    private func canSend(_ rights: TelegramChatBannedRightsFlags) -> Bool {
        let cachedData = chatInteraction?.presentationCachedData
        guard let peer = chatInteraction?.peer, let text = permissionText(from: peer, for: rights, cachedData: cachedData) else { return true }
        LoomAppUI.toast(text, for: context.window)
        return false
    }

    private func sendPickerFile(_ file: TelegramMediaFile, silent: Bool, scheduled: Bool, collectionId: EngineItemCollectionId?, tab: EntertainmentState) {
        if canSend(tab == .stickers ? .banSendStickers : .banSendGifs) {
            let carriesQuery = selectedTab.map { plan.queryTabs[tab]?.contains($0) == true } ?? false
            let query = carriesQuery ? selectedController.currentState["query"]?.asString : nil
            chatInteraction?.sendFile(file, silent: silent, query: query, scheduled: scheduled, collectionId: collectionId)
        }
        panelScreen?.closePopover()
    }

    private let presentation: TelegramPresentationTheme?

    public static func screen(context: any AccountContextProtocol, mode: Mode = .common, size: CGSize = CGSize(width: 350, height: 350), presentation: TelegramPresentationTheme? = nil) -> LoomScreenHost {
        let panel = EntertainmentPanel(context: context, mode: mode, presentation: presentation)
        let screen = panel.sections.isEmpty ? nil : LoomScreens.controller("entertainment.panel", context: context, native: ["panel": panel]) as? LoomScreenController
        for page in panel.pages + [screen] { page?.presentationOverride = presentation }
        screen?._frameRect = size.bounds
        return screen ?? LoomScreenHost(frame: size.bounds)
    }

    private init(context: any AccountContextProtocol, mode: Mode, presentation: TelegramPresentationTheme?) {
        self.context = context
        self.presentation = presentation
        let plan = EntertainmentPanel.tabPlan(stored: DeviceSettings.entertainmentState, hostMode: mode.rawValue)
        let emojiPanel = self.emojiPanel, mediaChat = self.mediaChat
        let built = plan.tabs.compactMap { state -> PanelSection? in
            let controller: LoomScreenController?
            switch state {
            case .emoji:
                controller = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": .string(plan.emojiMode.rawValue), "glass": .bool(true), "bottomInset": .int(Int(entertainmentTabsAreaHeight)), "defersFullSetUntilShown": .bool(true)], native: ["panel": emojiPanel, "presentation": presentation as Any]) as? LoomScreenController
                controller?.analyticsScreen = .chatInputEmoji
            case .stickers:
                controller = LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": .string(mode.rawValue), "bottomInset": .int(Int(entertainmentTabsAreaHeight))], native: ["chat": mediaChat]) as? LoomScreenController
            case .gifs:
                controller = LoomScreens.controller("entertainment.gifs", context: context, state: ["mode": .string(mode.rawValue), "bottomInset": .int(Int(entertainmentTabsAreaHeight))], native: ["chat": mediaChat]) as? LoomScreenController
            }
            return controller.map { PanelSection(state: state, controller: $0) }
        }
        let index = built.firstIndex { $0.state == plan.initial } ?? 0
        self.sections = built
        self.plan = plan
        self.selectedIndex = index
    }

    func setDocked(willFloat: (() -> Void)?) {
        willAppearFloating = willFloat
        updateShellState()
    }
    
    deinit {
        if let glassSettingObserver {
            NotificationCenter.default.removeObserver(glassSettingObserver)
        }
        pageReady.dispose()
        languageDisposable.dispose()
        preparationDisposable.dispose()
        pendingDisposable.dispose()
    }

    
    private func perform(_ event: String, _ args: [Value]) {
        guard let screen = panelScreen else { return }
        let animated = screen.appearanceAnimated
        switch event {
        case "sectionChrome":
            guard let visible = args.first else { return }
            for section in sections { section.controller.set("menuPanel", visible) }
        case "closePremium": closePremium()
        case "show", "scrollUp":
            guard let state = Self.state(args.first?.asString), let index = index(of: state) else { return }
            if event == "show" { show(state) } else { sections[index].controller.handle("scrollup") }
        case "appearance":
            guard args.count == 3, let index = args[1].asInt, sections.indices.contains(index) else { return }
            let controller = sections[index].controller, moves = args[2].isTruthy
            switch args[0].asString {
            case "willAppear": controller.viewWillAppear(moves)
            case "didAppear": controller.viewDidAppear(moves)
            case "willDisappear": controller.viewWillDisappear(moves)
            case "didDisappear": controller.viewDidDisappear(moves)
            default: break
            }
        case "selected":
            if let index = args.first?.asInt { didSelect(index) }
        case "paging":
            if args.count == 2, let position = args[0].asFiniteDouble { didPage(position: position, animated: args[1].isTruthy) }
        case "attach":
            prepare(selectedController)
            tabs("tabsAttach")
            pageReady.set((selectedController.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak screen] _ in
                screen?.set("pageReady", .bool(true))
            }))
            languageDisposable.set(appearanceSignal.start(next: { [weak self] _ in self?.updateTabsState() }))
        case "showPages":
            if screen.popover != nil { willAppearFloating?() }
            for section in sections { section.controller.handle("hostWillAppear") }
            tabs("tabsWillAppear", .bool(animated))
            updateTabsState()
        case "hidePages":
            cancelPendingSelect()
            tabs("tabsWillDisappear", .bool(animated))
            for section in sections { section.controller.handle("hostWillDisappear") }
            window?.removeAllHandlers(for: self)
        case "activate":
            tabs("tabsDidAppear", .bool(animated))
            installPagingHandlers()
            for section in sections where section.controller !== selectedController {
                section.controller.handle("prepare")
            }
        case "deactivate":
            tabs("tabsDidDisappear", .bool(animated))
            LoomCaches.relieveAllocatorSoon()
        default: break
        }
    }

    private func tabs(_ event: String, _ value: Value? = nil) {
        panelScreen?.handle(event, value.map { [$0] } ?? [])
    }

    private func prepare(_ controller: LoomScreenController) {
        guard !controller.isLoaded() else {
            return
        }
        controller._frameRect = panelScreen?.bounds ?? .zero
        controller.loadViewIfNeeded()
    }

    @discardableResult
    private func pageControl(at index: Int) -> EntertainmentHostedPageControl? {
        if let control = pageControls[index] {
            return control
        }
        guard sections.indices.contains(index) else {
            return nil
        }
        let controller = sections[index].controller
        prepare(controller)
        let control = EntertainmentHostedPageControl(hosting: controller.view, scroll: controller.platformView)
        pageControls[index] = control
        return control
    }

    private func page(named name: String) -> LoomNativeControl? {
        guard let state = EntertainmentPanel.state(name), let index = index(of: state) else {
            return nil
        }
        return pageControl(at: index)
    }

    public func show(_ state: EntertainmentState) {
        guard let index = index(of: state), index != pendingIndex else {
            return
        }
        cancelPendingSelect()
        guard index != selectedIndex else {
            return
        }
        let controller = sections[index].controller
        prepare(controller)
        pendingIndex = index
        tabs("tabPrepare", .int(index))
        pendingDisposable.set((controller.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak self] _ in
            guard let self, self.pendingIndex == index else {
                return
            }
            self.pendingIndex = nil
            _ = self.panelScreen?.handle("pick", [.int(index)])
        }))
    }

    private func cancelPendingSelect() {
        guard let index = pendingIndex else { return }
        pendingIndex = nil
        pendingDisposable.set(nil)
        tabs("tabCancel", .int(index))
    }

    private func didSelect(_ index: Int) {
        guard sections.indices.contains(index), index != selectedIndex else { return }
        if pendingIndex == index {
            pendingIndex = nil
            pendingDisposable.set(nil)
        } else {
            cancelPendingSelect()
        }
        selectedIndex = index
        tabs("tabCommit", .int(index))
        let state = sections[index].state
        DeviceSettings.changeEntertainmentState(state)
        chatInteraction?.setIsEmojiSection(state == plan.emojiSection)
    }

    private func didPage(position: Double, animated: Bool) {
        if animated {
            tabs("tabsSettled")
            return
        }
        cancelPendingSelect()
        tabs("tabTrack", .double(position))
    }

    private func installPagingHandlers() {
        window?.set(.Tab, nil, with: self, priority: .high) { [weak self] event -> KeyHandlerResult in
            guard let self, self.sections.count > 1 else { return .rejected }
            return self.panelScreen?.handle("nextTab", [.bool(event.modifiers.contains(.shift))]) == true ? .invoked : .rejected
        }
        window?.set(.All, nil, with: self, priority: .modal) { [weak self] event in self?.followMessage(event) ?? .rejected }
        window?.set(.mouseDown, with: self, priority: .modal) { [weak self] event in self?.followMessage(event) ?? .rejected }
        window?.set(.Return, nil, with: self, priority: .modal) { [weak self] event in
            guard let self, self.selectedTab == .emoji, !self.premiumShown,
                  event.modifiers.isDisjoint(with: [.option, .command, .control, .shift]) else { return .rejected }
            return self.selectedController.platformView?.handleTaking("key", [.string("return"), .list([]), .bool(event.isARepeat)]) == true ? .invoked : .rejected
        }
        window?.set(.scroll, with: self, priority: .modal) { [weak self] event -> KeyHandlerResult in
            return self?.handlePagerWheel(event) ?? .rejected
        }
    }

    private func followMessage(_ event: PlatformInputEvent) -> KeyHandlerResult {
        guard selectedTab == .emoji, let page = selectedController.platformView else { return .rejected }
        let message = (window?.focusTarget as? any LoomPageView)?.documentTextInput as? LoomTextEditor
        let isClick = event.keyPress == nil && !page.bounds.contains(page.convert(event.locationInWindow, from: nil))
        selectedController.handle("messageInput", [.string(message?.string ?? ""), .bool(isClick)])
        return .rejected
    }

    private func handlePagerWheel(_ event: PlatformInputEvent) -> KeyHandlerResult {
        guard !premiumShown, sections.count > 1, let panel = panelScreen?.platformView, panel.window === event.hostWindow else { return .rejected }
        if event.scrollPhase == .began || event.scrollPhase == .mayBegin {
            pagerWheelRejected = !canPage(with: event, in: panel)
        }
        return !pagerWheelRejected && event.loomEvent.map(panel.pagerWheel) == true ? .invoked : .rejected
    }

    private func canPage(with event: PlatformInputEvent, in panel: any LoomPageView) -> Bool {
        guard selectedController.supportSwipes,
              let contentView = panel.window?.contentView,
              panel.bounds.contains(panel.convert(event.locationInWindow, from: nil)),
              let hit = contentView.hitTest(contentView.convert(event.locationInWindow, from: nil)),
              let page = pageControls[selectedIndex]?.view,
              hit.isDescendant(of: page) else {
            return false
        }
        return selectedController.platformView?.ownsHorizontalSwipe(atWindowPoint: event.locationInWindow, edgeZone: { _ in 0 }) != true
    }

    private func updateTabsState() {
        let colors = (presentation ?? theme).colors
        panelScreen?.set("data", EntertainmentPanel.record(tabs: sections.map(\.state), backing: LoomColorComponents.rgbRecord(colors.background.sRGB), overrideDark: presentation?.colors.isDark, dark: colors.isDark))
    }

    private func previewPremium(_ file: TelegramMediaFile) {
        premiumShown = true
        let frames = StickerPreviewFrames(file, context: context)
        premiumPreview = frames
        panelScreen?.set("premium", ["sticker": .string(frames.sticker ?? ""), "effect": .string(frames.effect ?? ""),
                                     "width": .double(Double(panelScreen?.bounds.width ?? 0)), "dark": .bool((presentation ?? theme).colors.isDark),
                                     "stickerDimensions": (file.dimensions?.size).map { .record(["width": .double(Double($0.width)), "height": .double(Double($0.height))]) } ?? .null,
                                     "effectDimensions": (file.premiumEffect?.dimensions.size).map { .record(["width": .double(Double($0.width)), "height": .double(Double($0.height))]) } ?? .null])
    }

    private func closePremium() {
        guard premiumShown else {
            return
        }
        premiumShown = false
        panelScreen?.set("premium", .null)
        premiumPreview = nil
    }

    private func updateShellState() {
        panelScreen?.set("shell", shellSettings.value)
    }

    private func warmShellMaterial() {
        guard let material = EntertainmentPanel.warmMaterial(shellSettings) else { return }
        LoomMaterialWarmup.warm(material, dark: (presentation ?? theme).colors.isDark)
    }

    private var shellSettings: EntertainmentPanel.ShellSettings {
        .init(floating: willAppearFloating == nil, liquidGlass: System.liquidGlassAvailable && System.liquidGlass,
              blurEnabled: System.blurEnabled, liteBlur: isLite(.blur))
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        glassSettingObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.updateShellState()
        }
        screen.state["page"] = .int(selectedIndex)
        screen.media = { [weak self] element, _ in
            let name = element.style.image
            guard name.hasPrefix(Self.pagePrefix) else { return nil }
            return self?.page(named: String(name.dropFirst(Self.pagePrefix.count)))
        }
    }

    public func attach(_ screen: LoomScreenController) {
        screen.isEmbeddedPage = true
        screen.isPopoverScreen = true
        screen.titleText = localizedString("Telegram.EntertainmentViewController")
        panelScreen = screen
        updateTabsState()
        updateShellState()
        screen.onEvent = { [weak self] name, args in self?.perform(name, args) }
        screen.hostedTextInputResponder = { [weak self] in
            guard let self, self.panelScreen?.popover != nil else { return nil }
            return self.selectedController.firstResponder()
        }
        screen.hostedEscape = { [weak self] in self?.selectedController.escapeKeyAction() ?? .rejected }
    }
}

extension EntertainmentPanel {
    struct ShellSettings: Encodable {
        let floating: Bool
        let liquidGlass: Bool
        let blurEnabled: Bool
        let liteBlur: Bool

        var value: Value { (try? LoomValueEncoder.encode(self)) ?? .null }
    }

    static let pagePrefix = "entertainment.page:"

    private static let tabIds: [EntertainmentState: String] = [.emoji: "emoji", .stickers: "stickers", .gifs: "gifs"]

    private static let planEvaluator: LoomDocumentEvaluator = {
        guard let document = try? LoomScreenSource.bundled(id: "entertainment.panel.plan", bundle: .module).bundledDocument() else {
            preconditionFailure("Missing bundled entertainment panel plan")
        }
        return LoomDocumentEvaluator(id: "entertainment.panel.plan", document: document, trust: .app)
    }()

    struct TabPlan {
        let tabs: [EntertainmentState]
        let initial: EntertainmentState?
        let emojiMode: EmojiesControllerMode
        let emojiSection: EntertainmentState?
        let queryTabs: [EntertainmentState: Set<EntertainmentState>]
    }

    static func tabPlan(stored: EntertainmentState, hostMode: String) -> TabPlan {
        var plan: LoomRecord?
        if case let .record(record)? = planEvaluator.value("planTabs", [tabIds[stored].map(Value.string) ?? .null, .string(hostMode)], slot: "tabPlan") {
            plan = record
        }
        func states(_ key: String) -> [EntertainmentState] { (plan?[key]?.asList ?? []).compactMap { state($0.asString) } }
        return TabPlan(tabs: states("tabs"), initial: state(plan?["initial"]?.asString),
                       emojiMode: plan?["emojiMode"]?.asString.flatMap(EmojiesControllerMode.init(rawValue:)) ?? .emoji,
                       emojiSection: state(plan?["emojiSection"]?.asString),
                       queryTabs: [.stickers: Set(states("stickerQueryTabs")), .gifs: Set(states("gifQueryTabs"))])
    }

    struct Geometry {
        let size: CGSize
        let tabsHeight: CGFloat
        let sidebarWidth: CGFloat
        let sidebarInsets: NSEdgeInsets
    }

    static func geometry(windowHeight: CGFloat = 0) -> Geometry? {
        guard case let .record(plan)? = planEvaluator.value("planPanelGeometry", [.double(Double(windowHeight))], slot: "panelGeometry"),
              case let .record(size)? = plan["size"], case let .record(sidebar)? = plan["sidebar"],
              case let .record(insets)? = sidebar["insets"] else { return nil }
        func number(_ value: Value?) -> CGFloat { CGFloat(value?.asFiniteDouble ?? 0) }
        return Geometry(size: CGSize(width: number(size["width"]), height: number(size["height"])), tabsHeight: number(plan["tabsHeight"]),
                        sidebarWidth: number(sidebar["width"]),
                        sidebarInsets: NSEdgeInsets(top: number(insets["top"]), left: number(insets["left"]), bottom: number(insets["bottom"]), right: number(insets["right"])))
    }

    static func warmMaterial(_ settings: ShellSettings) -> String? {
        planEvaluator.value("planWarmup", [settings.value], slot: "warmMaterial")?.asString
    }

    static func state(_ id: String?) -> EntertainmentState? {
        tabIds.first { $0.value == id }?.key
    }

    static func record(tabs: [EntertainmentState], backing: Value, overrideDark: Bool?, dark: Bool) -> Value {
        .record([
            "tabs": .list(tabs.compactMap { tabIds[$0].map(Value.string) }),
            "backing": backing,
            "overrideDark": overrideDark.map(Value.bool) ?? .null,
            "dark": .bool(dark),
        ])
    }
}
