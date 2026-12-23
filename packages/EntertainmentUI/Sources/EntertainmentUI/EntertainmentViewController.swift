import InputView
import Foundation
import ChatPermissions
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramCore

import Postbox
import InAppSettings
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import ChatModeTypes
import InputDataUI
import LoomCore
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
    public var sendSticker: (TelegramMediaFile, Bool, Bool, ItemCollectionId?) -> Void = { _, _, _, _ in }
    public var sendGIF: (TelegramMediaFile, Bool, Bool) -> Void = { _, _, _ in }
    public var dragItem: ((EntertainmentDragItem, CGImage?, EntertainmentStickerDrag) -> Void)?
    var close: () -> Void = {}
    public var showStickerPremium: (TelegramMediaFile, LoomHost) -> Void = { _, _ in }

    public init(_ _: EntertainmentState, peerId _: PeerId) {}
}

private let entertainmentTabsAreaHeight: CGFloat = EntertainmentPanel.geometry()?.tabsHeight ?? 0

public enum EntertainmentViewControllerMode: String {
    case common
    case selectAvatar
    case stories
    case intro
}

public final class EntertainmentPanel: NSObject, LoomScreenLibrary {
    private let context: any AccountContextProtocol
    private var window: Window? { panelScreen?.window }
    private let pageReady = MetaDisposable()

    public static func binding(_ host: AnyObject) -> EntertainmentPanel? {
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
    private let plan: EntertainmentPanel.TabPlan
    private let lifecycle: EntertainmentSectionsLifecycle
    private var pageControls: [Int: EntertainmentHostedPageControl] = [:]
    private var pendingIndex: Int?
    private let pendingDisposable = MetaDisposable()
    private var pagerWheelRejected = false

    private let preparationDisposable = MetaDisposable()
    private lazy var premiumPreview = StickerPremiumPreview(account: context.account)
    private var premiumShown = false
    private weak var panelScreen: LoomScreenController?
    private var willAppearFloating: (() -> Void)?
    private var glassSettingObserver: NSObjectProtocol?
    private var tabsTheme: PresentationTheme?
    public typealias Mode = EntertainmentViewControllerMode
    
    private let emojiPanel = EmojiesPanel()
    private let stickersChat = StickersPanelChat()
    private let gifChat = StickersPanelChat()
    
    private var selectedController: LoomScreenController {
        return sections[lifecycle.selectedIndex].controller
    }

    private var selectedTab: EntertainmentState? {
        guard sections.indices.contains(lifecycle.selectedIndex) else { return nil }
        return sections[lifecycle.selectedIndex].state
    }

    private func index(of state: EntertainmentState) -> Int? {
        sections.firstIndex { $0.state == state }
    }

    public func prepareForPresentation() {
        guard let panelScreen else { return }
        if panelScreen.isLoaded() {
            prepareReleasedData(of: selectedController)
            warmShellMaterial()
            return
        }
        DispatchQueue.main.async { [weak self, weak panelScreen] in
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

    private func prepareReleasedData(of controller: LoomScreenController) {
        controller.handle("prepare")
    }

    private func prepareHiddenSections() {
        let selected = self.selectedController
        for section in self.sections where section.controller !== selected {
            self.prepareReleasedData(of: section.controller)
        }
    }

    public func update(with chatInteraction: any ChatInteractionProtocol) -> Void {
        self.chatInteraction = chatInteraction
        
        let interactions = EntertainmentInteractions(FastSettings.entertainmentState, peerId: chatInteraction.peerId)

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
        stickersChat.update(interactions: interactions, chatInteraction: chatInteraction)
        gifChat.update(interactions: interactions, chatInteraction: chatInteraction)
        if let index = index(of: .gifs) { sections[index].controller.handle("chatUpdated") }
    }

    private func canSend(_ rights: TelegramChatBannedRightsFlags) -> Bool {
        let cachedData = chatInteraction?.presentationCachedData
        guard let peer = chatInteraction?.peer, let text = permissionText(from: peer, for: rights, cachedData: cachedData) else { return true }
        LoomAppUI.toast(text, for: context.window)
        return false
    }

    private func sendPickerFile(_ file: TelegramMediaFile, silent: Bool, scheduled: Bool, collectionId: ItemCollectionId?, tab: EntertainmentState) {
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
        screen?._frameRect = size.bounds
        return screen ?? LoomScreenHost(frame: size.bounds)
    }

    private init(context: any AccountContextProtocol, mode: Mode, presentation: TelegramPresentationTheme?) {
        self.context = context
        self.presentation = presentation
        let plan = EntertainmentPanel.tabPlan(stored: FastSettings.entertainmentState, hostMode: mode.rawValue)
        let emojiPanel = self.emojiPanel, stickersChat = self.stickersChat, gifChat = self.gifChat
        let built = plan.tabs.compactMap { state -> PanelSection? in
            let controller: LoomScreenController?
            switch state {
            case .emoji:
                controller = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": .string(plan.emojiMode.rawValue), "glass": .bool(true), "bottomInset": .int(Int(entertainmentTabsAreaHeight)), "defersFullSetUntilShown": .bool(true)], native: ["panel": emojiPanel, "presentation": presentation as Any]) as? LoomScreenController
                controller?.analyticsScreen = .chatInputEmoji
            case .stickers:
                controller = LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": .string(mode.rawValue), "bottomInset": .int(Int(entertainmentTabsAreaHeight))], native: ["chat": stickersChat]) as? LoomScreenController
            case .gifs:
                controller = LoomScreens.controller("entertainment.gifs", context: context, state: ["mode": .string(mode.rawValue), "bottomInset": .int(Int(entertainmentTabsAreaHeight))], native: ["chat": gifChat]) as? LoomScreenController
            }
            return controller.map { PanelSection(state: state, controller: $0) }
        }
        let index = built.firstIndex { $0.state == plan.initial } ?? 0
        self.sections = built
        self.plan = plan
        self.lifecycle = EntertainmentSectionsLifecycle(controllers: built.map { $0.controller }, selected: index)
        super.init()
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
        case "selected":
            if let index = args.first?.asInt { didSelect(index) }
        case "paging":
            if args.count == 2, let position = args[0].asFiniteDouble { didPage(position: position, animated: args[1].isTruthy) }
        case "attach":
            prepare(selectedController)
            lifecycle.attachSelected()
            pageReady.set((selectedController.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak screen] _ in
                screen?.set("pageReady", .bool(true))
            }))
            languageDisposable.set(appearanceSignal.start(next: { [weak self] appearance in
                guard let self else { return }
                self.tabsTheme = self.presentation ?? appearance.presentation
                self.updateTabsState()
            }))
        case "showPages":
            if screen.popover != nil { willAppearFloating?() }
            for section in sections { section.controller.handle("hostWillAppear") }
            lifecycle.willAppear(animated)
            updateTabsState()
        case "hidePages":
            cancelPendingSelect()
            lifecycle.willDisappear(animated)
            for section in sections { section.controller.handle("hostWillDisappear") }
            window?.removeAllHandlers(for: self)
        case "activate":
            lifecycle.didAppear(animated)
            installPagingHandlers()
            prepareHiddenSections()
        case "deactivate":
            lifecycle.didDisappear(animated)
            LoomCaches.relieveAllocatorSoon()
        default: break
        }
    }

    private func escape() -> KeyHandlerResult {
        if let selectedTab, plan.escapeTabs.contains(selectedTab),
           selectedController.loomView?.handleTaking("key", [.string("escape")]) == true {
            return .invoked
        }
        return selectedController.escapeKeyAction()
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
        let control = EntertainmentHostedPageControl(hosting: controller.view, scroll: controller.loomView)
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
        guard index != lifecycle.selectedIndex else {
            return
        }
        let controller = sections[index].controller
        prepare(controller)
        pendingIndex = index
        lifecycle.prepareAppearing(index)
        pendingDisposable.set((controller.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak self] _ in
            guard let self, self.pendingIndex == index else {
                return
            }
            self.pendingIndex = nil
            _ = self.panelScreen?.handle("pick", [.int(index)])
        }))
    }

    private func cancelPendingSelect() {
        guard let index = pendingIndex else {
            return
        }
        pendingIndex = nil
        pendingDisposable.set(nil)
        lifecycle.cancelAppearing(index)
    }

    private func didSelect(_ index: Int) {
        guard sections.indices.contains(index), index != lifecycle.selectedIndex else {
            return
        }
        if pendingIndex == index {
            pendingIndex = nil
            pendingDisposable.set(nil)
        } else {
            cancelPendingSelect()
        }
        lifecycle.commit(index)
        let state = sections[index].state
        FastSettings.changeEntertainmentState(state)
        chatInteraction?.setIsEmojiSection(state == plan.emojiSection)
    }

    private func didPage(position: Double, animated: Bool) {
        if animated {
            lifecycle.settled()
            return
        }
        cancelPendingSelect()
        lifecycle.track(position: CGFloat(position))
    }

    private func installPagingHandlers() {
        window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.sections.count > 1 else {
                return .rejected
            }
            return self.panelScreen?.handle("nextTab") == true ? .invoked : .rejected
        }, with: self, for: .Tab, priority: .high)
        window?.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            return self?.handlePagerWheel(event) ?? .rejected
        }, with: self, for: .scroll, priority: .modal)
    }

    private func handlePagerWheel(_ event: PlatformInputEvent) -> KeyHandlerResult {
        guard !premiumShown, sections.count > 1, let loomView = panelScreen?.loomView, loomView.window === event.hostWindow else {
            return .rejected
        }
        if event.scrollPhase == .began || event.scrollPhase == .mayBegin {
            pagerWheelRejected = !canPage(with: event, in: loomView)
        }
        guard !pagerWheelRejected else {
            return .rejected
        }
        return loomView.pagerWheel(event) ? .invoked : .rejected
    }

    private func canPage(with event: PlatformInputEvent, in loomView: LoomView) -> Bool {
        guard selectedController.supportSwipes,
              let contentView = loomView.window?.contentView,
              loomView.bounds.contains(loomView.convert(event.locationInWindow, from: nil)),
              let hit = contentView.hitTest(contentView.convert(event.locationInWindow, from: nil)),
              let page = pageControls[lifecycle.selectedIndex]?.view,
              hit.isDescendant(of: page) else {
            return false
        }
        return selectedController.loomView?.ownsHorizontalSwipe(atWindowPoint: event.locationInWindow, edgeZone: { _ in 0 }) != true
    }

    private func updateTabsState() {
        let current = tabsTheme ?? presentation ?? theme
        let backing = LoomColorComponents.rgbRecord(current.colors.background.sRGB)
        panelScreen?.set("data", EntertainmentPanel.record(tabs: sections.map(\.state), backing: backing, overrideDark: presentation?.colors.isDark, dark: current.colors.isDark))
    }

    private func previewPremium(_ file: TelegramMediaFile) {
        premiumShown = true
        panelScreen?.set("premium", premiumPreview.rawRecord(file: file, width: panelScreen?.bounds.width ?? 0, dark: theme.colors.isDark))
    }

    private func closePremium() {
        guard premiumShown else {
            return
        }
        premiumShown = false
        panelScreen?.set("premium", .null)
        premiumPreview.reset()
    }

    private func updateShellState() {
        panelScreen?.set("shell", shellSettings.value)
    }

    private func warmShellMaterial() {
        guard let material = EntertainmentPanel.warmMaterial(shellSettings) else {
            return
        }
        LoomMaterialWarmup.warm(material, dark: (tabsTheme ?? presentation ?? theme).colors.isDark)
    }

    private var shellSettings: EntertainmentPanel.ShellSettings {
        .init(floating: willAppearFloating == nil, liquidGlass: System.liquidGlassAvailable && System.liquidGlass,
              blurEnabled: System.blurEnabled, liteBlur: TelegramUtilsHooks.shared.isLite(.blur))
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        glassSettingObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.updateShellState()
        }
        screen.state["page"] = .int(lifecycle.selectedIndex)
        screen.media = { [weak self] element, _ in
            let name = element.style.image
            guard name.hasPrefix(Self.pagePrefix) else { return nil }
            return self?.page(named: String(name.dropFirst(Self.pagePrefix.count)))
        }
        screen.layers = { [weak self] in self?.premiumPreview.hostedLayer(for: $0) }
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
        screen.hostedEscape = { [weak self] in self?.escape() ?? .rejected }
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

    private static let planDocument: Document = {
        guard let document = try? LoomScreenSource.bundled(id: "entertainment.panel.plan", bundle: .module).bundledDocument() else {
            preconditionFailure("Missing bundled entertainment panel plan")
        }
        return document
    }()

    struct TabPlan {
        let tabs: [EntertainmentState]
        let initial: EntertainmentState?
        let emojiMode: EmojiesControllerMode
        let escapeTabs: Set<EntertainmentState>
        let emojiSection: EntertainmentState?
        let queryTabs: [EntertainmentState: Set<EntertainmentState>]
    }

    static func tabPlan(stored: EntertainmentState, hostMode: String) -> TabPlan {
        let runtime = LoomRuntime(document: planDocument, trust: .app)
        var plan: LoomRecord?
        if runtime.handle("planTabs", [tabIds[stored].map(Value.string) ?? .null, .string(hostMode)]), case let .record(record)? = runtime.value(of: "tabPlan") {
            plan = record
        }
        func states(_ key: String) -> [EntertainmentState] { (plan?[key]?.asList ?? []).compactMap { state($0.asString) } }
        return TabPlan(tabs: states("tabs"), initial: state(plan?["initial"]?.asString),
                       emojiMode: plan?["emojiMode"]?.asString.flatMap(EmojiesControllerMode.init(rawValue:)) ?? .emoji,
                       escapeTabs: Set(states("escapeTabs")),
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
        let runtime = LoomRuntime(document: planDocument, trust: .app)
        guard runtime.handle("planPanelGeometry", [.double(Double(windowHeight))]),
              case let .record(plan)? = runtime.value(of: "panelGeometry"),
              case let .record(size)? = plan["size"], case let .record(sidebar)? = plan["sidebar"],
              case let .record(insets)? = sidebar["insets"] else { return nil }
        func number(_ value: Value?) -> CGFloat { CGFloat(value?.asFiniteDouble ?? 0) }
        return Geometry(size: CGSize(width: number(size["width"]), height: number(size["height"])), tabsHeight: number(plan["tabsHeight"]),
                        sidebarWidth: number(sidebar["width"]),
                        sidebarInsets: NSEdgeInsets(top: number(insets["top"]), left: number(insets["left"]), bottom: number(insets["bottom"]), right: number(insets["right"])))
    }

    static func warmMaterial(_ settings: ShellSettings) -> String? {
        let runtime = LoomRuntime(document: planDocument, trust: .app)
        guard runtime.handle("planWarmup", [settings.value]) else { return nil }
        return runtime.value(of: "warmMaterial")?.asString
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
