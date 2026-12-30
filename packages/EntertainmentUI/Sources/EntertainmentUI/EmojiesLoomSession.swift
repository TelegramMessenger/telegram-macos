import LoomTelegramAPI
import AppAnalytics
import FoundationUtils
import ChatModeTypes
import EmojiCatalog
import Foundation
import InAppSettings
import InlineStickerLayer
import FeatureNavigation
import InputDataUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Strings
import SwiftSignalKit
import PlatformServices
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramMedia
import TelegramTheme
import TelegramUtils

public final class EmojiesPanel {
    enum Change {
        case chat
        case selection
    }

    public private(set) var interactions: EntertainmentInteractions?
    public private(set) var peerId: EnginePeer.Id?
    private(set) var supergroupId: EnginePeer.Id?
    public private(set) var selectedItems: [EmojiesSectionRowItem.SelectedItem]
    public private(set) var externalTopic: (title: String, iconColor: Int32)?
    public var closeCurrent: (() -> Void)?
    var onUpdate: ((Change) -> Void)?
    var carryReactions: (([(StickerFrame, CGRect)]) -> [String: ReactionCarry])?

    public init(selectedItems: [EmojiesSectionRowItem.SelectedItem] = []) {
        self.selectedItems = selectedItems
    }

    public func update(with interactions: EntertainmentInteractions?, chatInteraction: any ChatInteractionProtocol) {
        update(interactions, peerId: chatInteraction.peerId, supergroup: chatInteraction.peer.flatMap { $0.isSupergroup ? $0.id : nil })
    }

    fileprivate func update(_ interactions: EntertainmentInteractions?, peerId: EnginePeer.Id, supergroup: EnginePeer.Id? = nil) {
        self.interactions = interactions
        self.peerId = peerId
        self.supergroupId = supergroup
        onUpdate?(.chat)
    }

    public func setSelectedItems(_ selectedItems: [EmojiesSectionRowItem.SelectedItem]) {
        self.selectedItems = selectedItems
        onUpdate?(.selection)
    }

    public func setSelectedItem(_ selectedItem: EmojiesSectionRowItem.SelectedItem?) {
        setSelectedItems(selectedItem.map { [$0] } ?? [])
    }

    public func setExternalForumTitle(_ title: String, iconColor: Int32 = 0, selectedItem: EmojiesSectionRowItem.SelectedItem? = nil) {
        externalTopic = (title, iconColor)
        setSelectedItem(selectedItem)
    }
}

struct ReactionCarry {
    let layer: SimpleLayer
    let start: CGRect
    let end: CGRect
}

extension EmojiesLoomSession {
    struct Options {
        var presentation: TelegramPresentationTheme?
        var tint: PlatformColor?
        var tintHex: String?
        var ignorePremium: Bool
        var orderedTags: [RecentReactionItem]?
        var glass: Bool
        var glassSurface: Bool
        var bottomInset: CGFloat
        var popupMaterial: String = ""
        var defersFullSetUntilShown: Bool
        var staticEmojiFilter: ((String) -> Bool)?
    }
}

private struct EmojiesMediaSpec {
    enum Kind {
        case file(TelegramMediaFile, Bool)
        case item(EmojiesItem, Bool)
        case emojiId(Int64, Bool)
        case categoryId(Int64)
    }
    let kind: Kind
}

public final class EmojiesLoomSession: LoomBoundLibrary, LoomAppDataHost {
    private func apply(_ command: LoomEmojiCommand, _ call: LoomCall) {
        switch command {
        case let .visibility(event):
            view = (call.origin as? LoomView) ?? view
            visibility(event)
        case let .focus(focused): setSearchFocused(focused, origin: call.origin as? LoomView)
        case let .insert(text, id): sendUnicode(text, elementId: id, call: call)
        case let .custom(item, pack, timeout, id): sendAnimated(itemId: item, packId: pack, timeout: timeout, elementId: id, call: call)
        case let .large(item, id): sendLarge(itemId: item, elementId: id, call: call)
        case let .copy(item, pack, text, animated): copyItem(itemId: item, packId: pack, text: text, animated: animated)
        case .peek: peek(call: call)
        case let .drag(kind, item, ended): dragItem(kind: kind, itemId: item, ended: ended, call: call)
        case let .openSet(pack): viewSet(packId: pack)
        case let .exportSet(action, pack): devPackAction(action: action, packId: pack)
        case let .exportItem(action, item): devItemAction(action: action, itemId: item)
        case .close: panel.closeCurrent?()
        }
    }

    private struct Host: Equatable {
        var isSelfChat = false
        var canDrag = false
        var canSendLarge = false
        var isDark = false
        var topicTitle = ""
        var topicColor: Int32 = 0
    }

    let context: any AccountContextProtocol
    let mode: EmojiesControllerMode
    let panel: EmojiesPanel
    let presentation: TelegramPresentationTheme?
    let ignorePremium: Bool
    let orderedTags: [RecentReactionItem]?
    let defersFullSetUntilShown: Bool
    let staticEmojiFilter: ((String) -> Bool)?

    weak var view: LoomView? {
        didSet {
            guard view !== oldValue else { return }
            view?.pacesHostedStartsWhileScrolling = true
            if loadsReactionPacksFirst { view?.lazyMargin = 0.5 }
        }
    }
    private var groupPackPeerId: EnginePeer.Id??
    private var isAppearing = false
    private var isHostVisible = false
    private let groupPackPromise = Promise<(StickerPackCollectionInfo, [StickerPackItem])?>(nil)

    private var interactions: EntertainmentInteractions? { panel.interactions }
    private let tint: PlatformColor?
    private let customTint: String?

    private let playbackPlans: [EmojiesPlayback]
    private let catalogLoading: PanelCatalogLoading
    private let rules: PanelCatalogLoading.Mode
    private let isGlass: Bool
    private let glassSurface: Bool
    private let bottomInset: CGFloat
    private var releaseData: (() -> Void)?, rebuildData: (() -> Void)?, awaitsRebuild = false
    private let collectionsCache = Atomic(value: [EngineItemCollectionId: PickerEmojiData.CachedPack]())
    private var statusTask: MetaDisposable?
    private weak var searchResults: EmojiSearchContext?
    private let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
    private let didShow = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let reactionPackPreviewPublished = ValuePromise(false, ignoreRepeated: true)
    private let frames = Promise<EmojiesFrame>(EmojiesFrame())
    private let hostPromise: ValuePromise<Host>
    private var host: Host { didSet { hostPromise.set(host) } }
    private let selectionPromise: ValuePromise<[EmojiesSectionRowItem.SelectedItem]>
    private let dataDisposable = MetaDisposable()
    private let publishDisposable = MetaDisposable()
    private let selectionDisposable = MetaDisposable()
    private let themeDisposable = MetaDisposable()
    private let linkedPack = Atomic(value: false)
    private var frame = EmojiesFrame()
    private var foundFrame = EmojiesFrame()
    private var hostItems: [EngineMedia.Id: EmojiesItem] = [:]
    private var segments: Value?
    private let pickerFrames = PickerFrames()
    private let fileResolver = EmojiesFileResolver(capacity: 384)
    private var cachedTheme: TelegramPresentationTheme { presentation ?? theme }
    private var loadsReactionPacksFirst: Bool { rules.reactionsFirst }
    var analyticsScreen: AnalyticsScreen? { rules.analytics.flatMap(AnalyticsScreen.init(rawValue:)) }

    private let popupMaterial: String
    private var arguments: LoomScreenArguments?

    public convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let state = arguments.state, color: PlatformColor? = arguments.native("color")
        let selected = state["selectedId"]?.asInt.map { [EmojiesSectionRowItem.SelectedItem(source: .custom(Int64($0)), type: .normal)] }
        self.init(context: context, mode: state["mode"]?.asString.flatMap(EmojiesControllerMode.init(rawValue:)) ?? .emoji,
            panel: arguments.native("panel") ?? EmojiesPanel(selectedItems: selected ?? []),
            options: Options(presentation: arguments.native("presentation"), tint: color, tintHex: color?.loomSRGBHex,
                ignorePremium: state["ignorePremium"] == true, orderedTags: arguments.native("orderedTags"), glass: state["glass"] == true,
                glassSurface: state["glassSurface"] == true, bottomInset: CGFloat(state["bottomInset"]?.asDouble ?? 0),
                popupMaterial: state["popupMaterial"]?.asString ?? "", defersFullSetUntilShown: state["defersFullSetUntilShown"] == true,
                staticEmojiFilter: arguments.native("staticEmojiFilter")))
        self.arguments = arguments
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        if !popupMaterial.isEmpty { panel.carryReactions = { [weak self] in self?.carryReactions($0) ?? [:] } }
        screen.state["width"] = popupMaterial.isEmpty ? 350 : 320
        screen.state["popoverBackground"] = glassSurface ? "clear" : ""
        let libraries = LoomLibraries([LoomTelegramLibraries.emojiPanel, LoomTelegramLibraries.app])
        LoomListCommand.content(libraries) { [weak self] key, _, _ in
            self?.mediaSource(key).map(Value.string) ?? .null
        }
        LoomEmojiCommand.install(libraries, time: { PlatformClock.now }, controlClick: {
            Platform.current.input.currentEvent?.modifiers.contains(.control) == true
        }, selection: subscribeSelection, perform: apply)
        screen.libraries = libraries
        screen.layers = { [weak self] in self?.makeHostedLayer(for: $0) }
    }

    public func attach(_ screen: LoomScreenController) {
        guard let arguments else { return }
        self.arguments = nil
        if presentation !== theme { screen.presentationOverride = presentation }
        if let analyticsScreen { screen.analyticsScreen = analyticsScreen }
        if let chat: any ChatInteractionProtocol = arguments.native("chatInteraction") {
            if let interactions = EntertainmentPanel.binding(context.bindings.entertainment())?.interactions {
                panel.update(with: interactions, chatInteraction: chat)
            }
            screen.analyticsScreen = .chatInputEmoji
        } else if arguments.state["input"] == true || mode == .selectAvatar || mode == .backgroundIcon {
            let peerId = arguments.state["peerId"]?.asInt.map { EnginePeer.Id(Int64($0)) } ?? context.peerId
            let interactions = EntertainmentInteractions(mode == .selectAvatar ? .stickers : .emoji, peerId: peerId)
            interactions.bindPicker(screen)
            panel.update(interactions, peerId: peerId)
            if arguments.state["input"] == true && ignorePremium { screen.analyticsScreen = .appEmojiPicker }
        }
        screen._frameRect = NSMakeRect(0, 0, popupMaterial.isEmpty ? 350 : 320, 300)
    }

    init(context: any AccountContextProtocol, mode: EmojiesControllerMode, panel: EmojiesPanel, options: EmojiesLoomSession.Options) {
        self.popupMaterial = options.popupMaterial
        self.context = context
        self.mode = mode
        self.panel = panel
        self.presentation = options.presentation
        self.tint = options.tint
        self.customTint = options.tintHex
        self.ignorePremium = options.ignorePremium
        self.orderedTags = options.orderedTags
        self.defersFullSetUntilShown = options.defersFullSetUntilShown
        self.staticEmojiFilter = options.staticEmojiFilter
        self.playbackPlans = EmojiesPlayback.load(mode: mode.rawValue)
        let loading = PanelCatalogLoading()
        self.catalogLoading = loading
        self.rules = loading.mode(mode)
        self.isGlass = options.glass || options.glassSurface
        self.glassSurface = options.glassSurface
        self.bottomInset = options.bottomInset
        self.selectionPromise = ValuePromise(panel.selectedItems, ignoreRepeated: true)
        self.host = Host(isDark: (options.presentation ?? theme).colors.isDark)
        self.hostPromise = ValuePromise(host, ignoreRepeated: true)
        panel.onUpdate = { [weak self] change in
            self?.panelChanged(change)
        }
        if panel.peerId != nil {
            panelChanged(.chat)
        }
    }

    deinit {
        dataDisposable.dispose()
        publishDisposable.dispose()
        selectionDisposable.dispose()
        themeDisposable.dispose()
    }

    private func panelChanged(_ change: EmojiesPanel.Change) {
        switch change {
        case .chat:
            chatUpdated()
        case .selection:
            selectionPromise.set(panel.selectedItems)
            if let topic = panel.externalTopic {
                host.topicTitle = topic.title
                host.topicColor = topic.iconColor
            }
        }
    }

    private func chatUpdated() {
        guard let peerId = panel.peerId else { return }
        host.isSelfChat = context.peerId == peerId
        host.canDrag = interactions?.dragItem != nil
        host.canSendLarge = interactions?.sendLargeReaction != nil
        let supergroupId = rules.groupPack ? panel.supergroupId : nil
        guard groupPackPeerId != .some(supergroupId) else { return }
        groupPackPeerId = .some(supergroupId)
        groupPackPromise.set(supergroupId.map { PickerEmojiData.groupPack(context.engine, peerId: $0) } ?? .single(nil))
    }

    func visibility(_ event: String) {
        switch event {
        case "willAppear": isAppearing = true
        case "willDisappear": isAppearing = false
        case "hostWillAppear": isHostVisible = true
        case "hostWillDisappear": isHostVisible = false
        default: break
        }
        switch event {
        case "willAppear", "willDisappear": onStage.set(isAppearing)
        case "offstage": onStage.set(false)
        case "release":
            awaitsRebuild = true
            releaseData?()
        case "rebuild":
            onStage.set(true)
            rebuildData?()
        default: break
        }
        if event == "willAppear", !awaitsRebuild { _ = linkedPack.swap(false) }
        if isAppearing, isHostVisible || !defersFullSetUntilShown { didShow.set(true) }
    }

    func setSearchFocused(_ focused: Bool, origin: LoomView?) {
        (origin ?? view)?.handlerWindow?.setTyping(focused, over: context.window)
    }

    static func elementRectInWindow(_ elementId: String, call: LoomCall, target: PlatformWindow, requireHostWindow: Bool = false) -> CGRect? {
        guard let view = call.origin as? LoomView, !elementId.isEmpty, let element = view.element(id: elementId) else { return nil }
        let inWindow = view.convert(view.rect(of: element), to: nil)
        guard let hostWindow = view.window else { return requireHostWindow ? nil : inWindow }
        return hostWindow === target ? inWindow : target.convertFromScreen(hostWindow.convertToScreen(inWindow))
    }

    private func rectInWindow(elementId: String, call: LoomCall) -> NSRect {
        Self.elementRectInWindow(elementId, call: call, target: context.window) ?? .zero
    }

    func sendUnicode(_ emoji: String, elementId: String, call: LoomCall) {
        guard !emoji.isEmpty else { return }
        interactions?.sendEmoji(emoji, rectInWindow(elementId: elementId, call: call))
    }

    private func item(_ id: EngineMedia.Id) -> EmojiesItem? {
        frame.items[id] ?? foundFrame.items[id] ?? hostItems[id]
    }

    private func pack(_ id: String) -> EmojiesPack? {
        frame.packs[id] ?? foundFrame.packs[id]
    }

    private func lookupItem(_ itemId: String) -> EmojiesItem? {
        EmojiesItem.parseKey(itemId).flatMap(item)
    }

    private func withItemFile(_ itemId: String, _ f: @escaping (EmojiesItem, TelegramMediaFile) -> Void) {
        guard let item = lookupItem(itemId) else { return }
        if let file = fileResolver.file(for: item) {
            f(item, file)
        } else {
            _ = fileResolver.resolve(item) { file in
                f(item, file)
            }
        }
    }

    func sendAnimated(itemId: String, packId: String, timeout: Int32?, elementId: String, call: LoomCall) {
        guard lookupItem(itemId) != nil else { return }
        let packInfo = pack(packId)?.info
        let rect = rectInWindow(elementId: elementId, call: call)
        let payload = rules.sendPayload
        if payload == "pack" {
            _ = linkedPack.swap(packInfo != nil)
        }
        withItemFile(itemId) { [weak self] item, file in
            guard let self else { return }
            let packItem = item.stickerPackItem(file)
            switch payload {
            case "pack":
                self.interactions?.sendAnimatedEmoji(packItem, nil, packInfo, nil, rect)
            case "gift":
                self.interactions?.sendAnimatedEmoji(packItem, self.frame.gifts[item.fileId], nil, timeout, rect)
            default:
                self.interactions?.sendAnimatedEmoji(packItem, nil, nil, nil, rect)
            }
        }
    }

    func sendLarge(itemId: String, elementId: String, call: LoomCall) {
        guard lookupItem(itemId) != nil, interactions?.sendLargeReaction != nil else { return }
        Platform.current.haptics.perform(.levelChange, performanceTime: .default)
        let rect = rectInWindow(elementId: elementId, call: call)
        withItemFile(itemId) { [weak self] item, file in
            self?.interactions?.sendLargeReaction?(item.stickerPackItem(file), rect)
        }
    }

    func peek(call: LoomCall) {
        guard let view = call.origin as? LoomView, let window = view.hostWindow else { return }
        let preview = PickerPressPreview(view: view, picker: .emoji, file: { [weak self] key in
            self?.mediaFile(for: key)
        })
        startModalPreviewHandle(preview, window: window, context: context)
    }

    func dragItem(kind: String, itemId: String, ended: Bool, call: LoomCall) {
        guard let drag = interactions?.dragItem else { return }
        let point = Platform.current.input.mouseLocation
        let phase: EntertainmentStickerDrag = ended ? .ended(point) : .moved(point)
        if kind == "unicode" {
            drag(.emoji(itemId), nil, phase)
        } else if let item = lookupItem(itemId), context.isPremium || !item.isPremium {
            if let file = fileResolver.file(for: item) {
                drag(.file(file), nil, phase)
            } else {
                fileResolver.prefetch([item])
            }
        }
    }

    func copyItem(itemId: String, packId: String, text: String, animated: Bool) {
        let info = pack(packId)?.info
        withItemFile(itemId) { _, file in
            let range = 0..<text.length
            copyToClipboard(.init(inputText: text, selectionRange: range, attributes: animated ? [.animated(range, text, file.fileId.id, file, info?.id)] : []))
        }
    }

    func viewSet(packId: String) {
        guard let section = pack(packId) else { return }
        context.showStickerPacks([.emoji(.name(section.info.shortName))])
    }

    private func prepareInstall(_ key: String) -> (StickerPackCollectionInfo, [StickerPackItem]?, Int)? {
        guard let section = pack(key) else { return nil }
        let attached = section.items.compactMap(\.attached)
        return (section.info, attached.count != section.items.count ? nil : attached, section.items.count)
    }

    func devPackAction(action: String, packId: String) {
        guard let section = pack(packId) else { return }
        let packInfo = section.info
        if action == "copyThumb" {
            let topItem = packInfo.thumbnailFile(preview: true) ?? section.first?.file._parse() ?? section.items.first.flatMap { fileResolver.file(for: $0) }
            let fileSignal: Signal<TelegramMediaFile?, NoError>
            if let thumbnailId = packInfo.thumbnailFileId {
                fileSignal = context.inlinePacksContext.load(fileId: thumbnailId)
            } else {
                fileSignal = .single(topItem)
            }
            _ = fileSignal.startStandalone(next: { [engine = context.engine] file in
                if let file { Self.copyThumbnail(PickerEmojiData.resourceData(engine, file: file)) }
            })
        } else if action == "saveAll" {
            let packId = section.info.id
            FeatureFilePanelsHooks.filePanel(with: [], canChooseDirectories: true, for: context.window, completion: { [context] paths in
                let dataSignal: Signal<[String?], NoError> = EntertainmentHooks.emojiPackContents(context.engine, packId, 0) |> mapToSignal { allItems in
                    combineLatest(allItems.map {
                        PickerEmojiData.resourceData(context.engine, file: $0.file._parse()) |> mapToSignal { data in
                            if let data {
                                return getAnimatedStickerThumb(data: data)
                            }
                            return .single(nil)
                        }
                    })
                } |> deliverOnMainQueue
                _ = pendingToast(dataSignal, for: context.window).startStandalone(next: { items in
                    guard let directory = paths?.first else { return }
                    for (i, file) in items.enumerated() {
                        if let file, (try? Data(contentsOf: URL(fileURLWithPath: file))) != nil {
                            let path = directory + "/" + "\(i + 1).png"
                            try? FileManager.default.moveItem(atPath: file, toPath: path)
                        }
                    }
                })
            })
        }
    }

    func devItemAction(action: String, itemId: String) {
        guard action == "copyThumb" else { return }
        withItemFile(itemId) { [engine = context.engine] _, file in
            if file.isAnimatedSticker { Self.copyThumbnail(PickerEmojiData.resourceData(engine, file: file) |> take(1)) }
        }
    }

    private static func copyThumbnail(_ data: Signal<Data?, NoError>) {
        _ = (data |> deliverOnMainQueue).startStandalone(next: { data in
            guard let data else { return }
            _ = getAnimatedStickerThumb(data: data).start(next: { path in
                if let path { Platform.current.pasteboard.writeFileURLs([URL(fileURLWithPath: path)]) }
            })
        })
    }

    private func mediaSpec(for key: String) -> EmojiesMediaSpec? {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch (parts[0], parts.count) {
        case ("emojiesFile", 3):
            return lookupItem(parts[1]).map { EmojiesMediaSpec(kind: .item($0, parts[2] != "0")) }
        case ("emojiesCat", 2):
            return Int64(parts[1]).map { EmojiesMediaSpec(kind: .categoryId($0)) }
        case ("emojiesClear", 2):
            let item = EmojiesItem(file: PanelStatusClear.file(icon: parts[1], tint: tint))
            hostItems[item.fileId] = item
            return EmojiesMediaSpec(kind: .item(item, false))
        case ("emojiesTab", 4):
            let singleFrame = parts[3] == "1"
            switch parts[1] {
            case "thumb":
                return pack(parts[2]).flatMap { $0.info.thumbnailFile(preview: true) }.map { EmojiesMediaSpec(kind: .file($0, singleFrame)) }
            case "fid":
                return Int64(parts[2]).map { EmojiesMediaSpec(kind: .emojiId($0, singleFrame)) }
            default:
                guard let source = pack(parts[2]),
                      let file = source.first?.file._parse() ?? source.items.first.flatMap({ fileResolver.file(for: $0) }) else { return nil }
                return EmojiesMediaSpec(kind: .file(file, singleFrame))
            }
        default:
            return nil
        }
    }

    private func mediaSource(_ key: String) -> String? {
        guard let spec = mediaSpec(for: key) else { return nil }
        let plan = playbackPlans[context.isLite(.emoji) ? 1 : 0]
        let mode = plan.standard.frameMode()
        switch spec.kind {
        case let .file(file, single):
            return pickerFrames.source(key, mode: single ? "still" : mode) { EmojiFrames.register(file: file, context: context) }
        case let .emojiId(id, single):
            return pickerFrames.source(key, mode: single ? "still" : mode) { EmojiFrames.register(fileId: id, context: context) }
        case let .categoryId(id):
            return pickerFrames.source(key, mode: mode == "still" ? "still:end=last" : "once:end=last") {
                EmojiFrames.register(fileId: id, context: context, explicitColor: (presentation ?? theme).colors.grayIcon)
            }
        case let .item(item, _):
            return pickerFrames.source(key, mode: mode) {
                EmojiFrames.register(fileId: item.fileId.id, file: fileResolver.file(for: item), context: context, resolveFile: { [weak self] _ in
                    Signal { subscriber in
                        guard let self else {
                            subscriber.putCompletion()
                            return EmptyDisposable
                        }
                        return self.fileResolver.resolve(item) { file in
                            subscriber.putNext(file)
                            subscriber.putCompletion()
                        } ?? EmptyDisposable
                    } |> runOn(.mainQueue())
                })
            }
        }
    }

    func mediaFile(for key: String) -> TelegramMediaFile? {
        guard let spec = mediaSpec(for: key) else { return nil }
        switch spec.kind {
        case let .file(file, _):
            return file
        case let .item(item, _):
            return fileResolver.file(for: item)
        default:
            return nil
        }
    }

    func carryReactions(_ frames: [(StickerFrame, CGRect)]) -> [String: ReactionCarry] {
        guard let view, let window = view.window, let root = view.layer,
              let scroll = view.firstScroll(), !frames.isEmpty else { return [:] }
        let viewport = view.rect(of: scroll)
        var sources: [EngineMedia.Id: (StickerFrame, CGRect)] = [:]
        for (source, screenFrame) in frames where sources[source.fileId] == nil {
            sources[source.fileId] = (source, view.convert(window.convertFromScreen(screenFrame), from: nil))
        }
        var carried: [String: ReactionCarry] = [:]
        view.forEachDescendant { cell in
            guard !sources.isEmpty, cell.style.id.hasPrefix("a."),
                  let media = cell.layoutChildren.first(where: { $0.kind == .media }),
                  case let .item(item, _)? = mediaSpec(for: media.style.image)?.kind,
                  let (source, start) = sources[item.fileId],
                  viewport.contains(view.rect(of: media)),
                  let slot = view.layer(of: media),
                  let hosted = hostedPool[hostedKey(for: media)], hosted.layer.superlayer === slot,
                  let carry = hosted.carry(source, from: slot.convert(start, from: root), into: slot) else { return }
            sources[item.fileId] = nil
            carried[cell.style.id] = carry
        }
        return carried
    }

    private func hostedKey(for element: any LoomMediaSlot) -> String {
        let image = element.image
        guard panel.carryReactions != nil, let cell = element.containerId, cell.hasPrefix("a.") else { return image }
        return image + ":" + cell
    }

    func makeHostedLayer(for element: any LoomMediaSlot) -> LoomHostedLayer? {
        let key = hostedKey(for: element)
        let playback = playbackPlans[context.isLite(.emoji) ? 1 : 0]
        #if DEBUG
        logPlayerChurn()
        #endif
        if let pooled = hostedPool[key], pooled.playback.poolKey == playback.poolKey, !isLive(pooled) {
            if pooled.layer.superlayer != nil {
                pooled.layer.removeFromSuperlayer()
                pooled.setPlayable(false)
            }
            #if DEBUG
            hostedReuses &+= 1
            #endif
            return pooled
        }
        guard let spec = mediaSpec(for: element.image) else { return nil }
        #if DEBUG
        hostedCreates &+= 1
        #endif
        let layer = EmojiesHostedLayer(account: context.account, resolver: fileResolver, spec: spec, playback: playback)
        if let size = element.mountedSize, let view {
            layer.updateSlot(element, size: size, theme: view.theme)
        }
        if hostedPool.updateValue(layer, forKey: key) == nil {
            hostedPoolOrder.append(key)
        }
        if hostedPoolOrder.count > Self.hostedPoolLimit {
            evictHostedLayer(keeping: key)
        }
        return layer
    }

    private static let hostedPoolLimit = 256
    #if DEBUG
    private var hostedCreates = 0
    private var hostedReuses = 0
    #endif

    private var hostedEvictionCursor = 0

    private func evictHostedLayer(keeping key: String) {
        let count = hostedPoolOrder.count
        var index = hostedEvictionCursor < count ? hostedEvictionCursor : 0
        for _ in 0 ..< count {
            let candidate = hostedPoolOrder[index]
            if candidate != key, let pooled = hostedPool[candidate], !isLive(pooled) {
                hostedPool.removeValue(forKey: hostedPoolOrder.remove(at: index))
                hostedEvictionCursor = index
                return
            }
            index += 1
            if index == count { index = 0 }
        }
        hostedEvictionCursor = index
    }

    private var liveAncestors = Set<ObjectIdentifier>()
    private var liveAncestorsResetScheduled = false

    private func isLive(_ hosted: EmojiesHostedLayer) -> Bool {
        #if os(macOS) && !LOOM_PORTABLE
        guard let host = hosted.layer.superlayer, var current = host.superlayer else { return false }
        let root = view?.layer
        var visited: [ObjectIdentifier] = []
        while true {
            let id = ObjectIdentifier(current)
            if current === root || liveAncestors.contains(id) {
                rememberLiveAncestors(visited)
                return true
            }
            visited.append(id)
            guard let next = current.superlayer else {
                guard current.delegate is LoomHost else { return false }
                rememberLiveAncestors(visited)
                return true
            }
            current = next
        }
        #else
        return hosted.isAttached
        #endif
    }

    private func rememberLiveAncestors(_ ids: [ObjectIdentifier]) {
        guard !ids.isEmpty else { return }
        liveAncestors.formUnion(ids)
        guard !liveAncestorsResetScheduled else { return }
        liveAncestorsResetScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.liveAncestors.removeAll(keepingCapacity: true)
            self?.liveAncestorsResetScheduled = false
        }
    }

    #if DEBUG
    private var churnLoggedAt: CFTimeInterval = 0
    private var churnLogged = (0, 0, 0, 0)

    private func logPlayerChurn() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - churnLoggedAt >= 1 else { return }
        let current = (hostedCreates, hostedReuses, InlineStickerPlayerCounters.created, InlineStickerPlayerCounters.destroyed)
        if churnLoggedAt > 0, current != churnLogged {
            NSLog("emoji panel churn/s: layers created=%d reused=%d players created=%d destroyed=%d", current.0 - churnLogged.0, current.1 - churnLogged.1, current.2 - churnLogged.2, current.3 - churnLogged.3)
        }
        churnLoggedAt = now
        churnLogged = current
    }
    #endif
    private var hostedPool: [String: EmojiesHostedLayer] = [:]
    private var hostedPoolOrder: [String] = []

    public func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case let .emojiKeywords(query):
            return PickerEmojiData.observeKeywords(context, query: query, update: update)
        case let .emojiFound(query, values, tokens, remote):
            guard !query.isEmpty || !values.isEmpty else {
                update(.null)
                return {}
            }
            let engine = context.engine
            let page = remote ? Self.searchRemote(engine, query.isEmpty ? nil : query, values, query.isEmpty ? "" : Platform.current.input.keyboardLocale) |> map(Optional.some) : .single(nil)
            return combineLatest(queue: .mainQueue(), PickerEmojiData.installedEmoji(engine, tokens: tokens), page).start(next: { [weak self] installed, page in
                guard let self else { return }
                self.searchResults = page?.3
                let found = self.found(Set(tokens), installed, page?.1 ?? [], page?.2 ?? FoundStickerSets())
                update(.record(LoomRecord(found.merging([
                    "query": .string(query), "values": .list(values.map(Value.string)),
                    "loading": .bool(page?.0 ?? false), "more": .bool(page != nil),
                ]) { $1 })))
            }).dispose
        default: break
        }
        view = (call.origin as? LoomView) ?? view
        fileResolver.load = PickerEmojiData.loadFiles(context.engine)
        groupPackPeerId = nil
        chatUpdated()
        startPipeline()
        themeDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            host.isDark = cachedTheme.colors.isDark
        }))
        let disposable = combineLatest(queue: .mainQueue(), frames.get(), hostPromise.get()).start(next: { [weak self] frame, host in
            guard let self else { return }
            update(value(frame, host))
            if loadsReactionPacksFirst, frame.ready {
                reactionPackPreviewPublished.set(true)
            }
            if awaitsRebuild, frame.ready {
                awaitsRebuild = false
                _ = linkedPack.swap(false)
            }
        })
        publishDisposable.set(disposable)
        return { [weak self] in
            self?.releaseData = nil
            self?.rebuildData = nil
            self?.publishDisposable.set(nil)
            self?.dataDisposable.set(nil)
            self?.themeDisposable.set(nil)
        }
    }

    public func perform(_ request: LoomActionRequest, call: LoomCall) {
        let engine = context.engine
        switch request.fields {
        case .setEmojiStatus(let inputEvent, let inputItemId):
            setStatus(inputItemId, event: inputEvent, call: call)
        case .moreEmoji:
            searchResults?.loadMore()
        case .setSkinTone(let inputEmoji, let inputModifier, let inputRecentSource):
            func nonEmpty(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }
            _ = modifySkinEmoji(inputEmoji, modifier: nonEmpty(inputModifier), recentEmoji: nonEmpty(inputRecentSource), engine: engine).startStandalone()
        case .forgetEmoji(let inputSource):
            _ = removeUsedEmoji(inputSource, engine: engine).startStandalone()
        case .forgetAnimatedEmoji(let inputItemId):
            guard let fileId = lookupItem(inputItemId)?.fileId else { return }
            _ = removeAnimatedUsedEmoji(fileId, engine: engine).startStandalone()
        case .clearRecentEmoji:
            _ = clearUsedEmoji(engine: engine).startStandalone()
        case .setFocusEmoji(let inputItemId):
            guard let fileId = lookupItem(inputItemId)?.fileId else { return }
            PickerEmojiData.setFocusIntentStatus(fileId.id, engine: engine)
        case .installSets(let inputIds):
            for key in inputIds {
                guard let (info, attached, minimum) = prepareInstall(key.text) else { continue }
                let items: Signal<[StickerPackItem], NoError>
                if let attached {
                    items = .single(attached)
                } else {
                    items = EntertainmentHooks.emojiPackContents(engine, info.id, minimum) |> mapToSignal { cached -> Signal<[StickerPackItem], NoError> in
                        if !cached.isEmpty, cached.count >= minimum { return .single(cached) }
                        return engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                            |> filter { if case .fetching = $0 { return false }; return true } |> take(1)
                            |> map { if case let .result(_, full, _) = $0, full.count >= minimum { return full }; return [] }
                    }
                }
                _ = (items |> filter { !$0.isEmpty } |> mapToSignal { engine.stickers.addStickerPackInteractively(info: info, items: $0) }).startStandalone()
            }
        default: break
        }
    }

    private func setStatus(_ id: String, event: String, call: LoomCall) {
        withItemFile(id) { [weak self] _, file in
            guard let self, context.isPremium, file.isCustomEmoji, statusTask == nil, !call.isCancelled else { return }
            let task = MetaDisposable()
            statusTask = task
            let engine = context.engine
            let signal = Signal<Value?, NoError> { subscriber in
                _ = engine.accountData.setEmojiStatusWithResult(file: file, expirationDate: nil)
                    .startStandalone(error: { _ in subscriber.putNext(.bool(false)) }, completed: { subscriber.putNext(.bool(true)) })
                return EmptyDisposable
            }
            let request = signal |> take(1) |> deliverOnMainQueue |> afterDisposed { [weak self, weak task] in
                Queue.mainQueue().justDispatch {
                    guard let self, let task, self.statusTask === task else { return }
                    self.statusTask = nil
                }
            }
            let window = call.hostWindow ?? context.hostWindow
            task.set(pendingToast(request, for: window, shouldPresent: { !call.isCancelled }).start(next: { [weak self, weak task] success in
                guard let self, let task, self.statusTask === task else { return }
                self.statusTask = nil
                if let success, !call.isCancelled { call.send(event, [success]) }
            }))
            call.onCancel { [weak task] in task?.dispose() }
        }
    }

    private static func searchRemote(_ engine: TelegramEngine, _ query: String?, _ values: [String], _ languageCode: String) -> Signal<(Bool, [TelegramMediaFile], FoundStickerSets, EmojiSearchContext), NoError> {
        let context = engine.stickers.emojiSearchContext(query: query, emoticon: values, inputLanguageCode: languageCode)
        let packs: Signal<(FoundStickerSets, Bool), NoError>
        if let query, !query.isEmpty {
            let remote = Signal<FoundStickerSets, NoError> { subscriber in
                var receivedResult = false
                return engine.stickers.searchEmojiSetsRemotely(query: query).start(next: { result in
                    receivedResult = true
                    subscriber.putNext(result)
                }, completed: {
                    if !receivedResult {
                        subscriber.putNext(FoundStickerSets())
                    }
                    subscriber.putCompletion()
                })
            }
            packs = engine.stickers.searchEmojiSets(query: query) |> mapToSignal { local in
                .single((local, true)) |> then(remote |> map { (local.merge(with: $0), false) })
            }
        } else {
            packs = .single((FoundStickerSets(), false))
        }
        return combineLatest(context.state, packs) |> map { [context] emoji, packs in
            (emoji.isLoadingMore || packs.1, emoji.items, packs.0, context)
        }
    }

    private static let selectionItemShape = LoomShape.builder(["key", "kind", "order", "type"])

    func subscribeSelection(_ update: @escaping (Value) -> Void) -> () -> Void {
        let disposable = (selectionPromise.get() |> deliverOnMainQueue).start(next: { items in
            update(.list(items.map { item in
                let kind: String
                let key: String
                switch item.source {
                case let .builtin(emoji):
                    kind = "builtin"
                    key = emoji
                case let .custom(id):
                    kind = "custom"
                    key = String(id)
                }
                return Self.selectionItemShape.make(.string(key), .string(kind), item.index.map(Value.int) ?? .null, .string(item.type.rawValue))
            }))
        })
        selectionDisposable.set(disposable)
        return { [weak self] in
            self?.selectionDisposable.set(nil)
        }
    }

    private func startPipeline() {
        let engine = context.engine
        let cache = collectionsCache
        let mode = self.mode
        let rules = self.rules
        let orderedTags = self.orderedTags
        let onStage = self.onStage
        let didShow = self.didShow
        let linkedPack = self.linkedPack
        let reactionPackPreviewPublished = self.reactionPackPreviewPublished
        let isEffects = mode == .messageEffects

        let categories = rules.categories.map { engine.stickers.emojiSearchCategories(kind: $0) } ?? .single(nil)
        let effects = isEffects ? engine.stickers.availableMessageEffects() : .single(nil)
        let defaults = rules.extraSource == "iconStatus" ? PickerEmojiData.packItems(engine, reference: .iconStatusEmoji) |> take(1) : .single([])
        let topics = rules.extraSource == "forumTopic" ? PickerEmojiData.packItems(engine, reference: .iconTopicEmoji) : .single([])
        let extras = combineLatest(queue: prepareQueue, categories, effects, defaults, topics, groupPackPromise.get())
        let peer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId))
        let account = combineLatest(queue: prepareQueue, peer, context.reactions.stateValue, recentUsedEmoji(engine: engine))
        let loading = catalogLoading.load(mode: mode, defersFullSet: defersFullSetUntilShown, hasLists: !rules.orderedLists.isEmpty)

        let installed: (Int) -> Signal<EmojiesInstalledView, NoError> = { limit in
            PickerEmojiData.observeCollections(engine, cache: cache, names: rules.orderedLists, limit: limit, templates: rules.templateOnly) |> map { entries, lists in
                EmojiesInstalledView(packs: entries.map { info, first, _, items in
                    EmojiesPack(kind: .installed, info: info, items: items.map { EmojiesItem(light: $0, collectionId: info.id) }, first: first)
                }, lists: lists)
            }
        }
        let full = installed(loading.fullLimit)
        var local = full
        if let initialLimit = loading.initialLimit {
            let pause: Signal<EmojiesInstalledView, NoError> = .complete() |> delay(loading.upgradeDelay, queue: prepareQueue)
            let wait = loading.waitForReveal ? didShow.get() |> take(1) |> mapToSignal { shown in
                shown ? pause : didShow.get() |> filter { $0 } |> take(1) |> mapToSignal { _ in .complete() }
            } : pause
            local = installed(initialLimit) |> take(1) |> then(wait) |> then(full)
        }

        let makeData: () -> Disposable = { [weak self] in
            let packs: Signal<(view: EmojiesInstalledView, featured: [FeaturedStickerPackItem], isPreview: Bool), NoError>
            if isEffects {
                packs = .single((view: EmojiesInstalledView(packs: [], lists: ([:], [:], [])), featured: [], isPreview: false))
            } else if let previewLimit = loading.reactionPreviewLimit {
                let complete = reactionPackPreviewPublished.get() |> filter { $0 } |> take(1) |> mapToSignal { _ in
                    PanelCatalogLoading.installedBeforeFeatured(local, featured: engine.account.viewTracker.featuredEmojiPacks(), emptyFeatured: [], onStage: onStage.get())
                        |> map { (view: $0.0, featured: $0.1, isPreview: false) }
                }
                packs = installed(previewLimit) |> take(1) |> map { (view: $0, featured: [], isPreview: true) } |> then(complete)
            } else {
                let featured = PanelCatalogLoading.whileOnStage(onStage.get(), full: engine.account.viewTracker.featuredEmojiPacks(), loading: loading, queue: prepareQueue,
                                                                 needsFullAtOnce: { linkedPack.with { $0 } })
                packs = combineLatest(local, featured) |> map { (view: $0.0, featured: $0.1, isPreview: false) }
            }
            let records = EmojiesPackRecords()
            let signal = combineLatest(queue: prepareQueue, packs, account, extras, onStage.get())
                |> filter { $0.3 }
                |> map { packs, account, extras, _ -> EmojiesFrame in
                    Self.frame(packs.view, packs.featured, budget: packs.isPreview ? loading.reactionPreviewBudget : 0, account, extras,
                               mode: mode, rules: rules, orderedTags: orderedTags, records: records)
                }
                |> distinctUntilChanged(isEqual: { $0.fields == $1.fields })
            return signal.start(next: { [weak self] frame in
                self?.frames.set(.single(frame))
            })
        }

        releaseData = { [weak self] in
            self?.didShow.set(false)
            self?.dataDisposable.set(nil)
            reactionPackPreviewPublished.set(false)
            self?.dropLookups()
            self?.frames.set(.single(EmojiesFrame()))
        }
        rebuildData = { [weak self] in self?.dataDisposable.set(makeData()) }
        dataDisposable.set(makeData())
    }

    private typealias Account = (peer: EnginePeer?, reactions: AvailableReactions?, recent: RecentUsedEmoji)
    private typealias Extras = (categories: EmojiSearchCategories?, effects: AvailableMessageEffects?, defaults: [StickerPackItem], topics: [StickerPackItem], group: PickerEmojiData.Group?)

    private static func frame(_ view: EmojiesInstalledView, _ featuredPacks: [FeaturedStickerPackItem], budget: Int, _ account: Account, _ extras: Extras,
                              mode: EmojiesControllerMode, rules: PanelCatalogLoading.Mode, orderedTags: [RecentReactionItem]?, records: EmojiesPackRecords) -> EmojiesFrame {
        let (peer, reactions, recent) = account
        let (categories, effects, defaults, topics, group) = extras
        let lists = view.lists
        let ownPacks = (group.map { [EmojiesPack(group: $0.0, $0.1)] } ?? []) + view.packs
        let featured = featuredPacks.map { pack in
            EmojiesPack(kind: .featured, info: pack.info._parse(), items: pack.topItems.map(EmojiesItem.init), first: pack.topItems.first)
        }
        var frame = EmojiesFrame()
        frame.ready = true
        frame.glyphs = rules.builtin ? emojiesInstance : nil
        let defaultFiles = defaults.map { $0.file._parse() }
        var statuses = defaultFiles
        for name in ["recentStatus", "featuredStatus", "featuredBackgroundIcon", "featuredChannelStatus"] {
            for item in lists.media[name] ?? [] { statuses.append(item.media._parse()) }
        }
        let available = reactions?.reactions.map { reaction in
            frame.reaction(reaction.value, mode == .channelReactions ? reaction.activateAnimation : reaction.selectAnimation, enabled: reaction.isEnabled)
        }
        let expirationDate: Int32? = peer?.emojiStatus?.expirationDate
        frame.fields["previewBudget"] = .int(budget)
        frame.fields["categories"] = categories?.pickerRows() ?? []
        frame.fields["messageEffects"] = .list((effects?.messageEffects ?? []).map { effect in
            ["hasAnimation": .bool(effect.effectAnimation != nil), "item": frame.add(EmojiesItem(file: effect.effectSticker._parse()))]
        })
        frame.fields["recentEmoji"] = .list(recent.emojies.map(Value.string))
        frame.fields["skins"] = .list(recent.skinModifiers.map { ["base": .string($0.emoji), "modifier": .string($0.modifier)] })
        frame.fields["recentAnimated"] = frame.recent(recent.animated, in: ownPacks)
        frame.fields["topics"] = frame.list(topics.map(EmojiesItem.init))
        frame.fields["topReactions"] = frame.reactions(orderedTags ?? lists.reactions[rules.topReactions] ?? [])
        frame.fields["recentReactions"] = frame.reactions(orderedTags ?? lists.reactions[rules.recentReactions] ?? [])
        frame.fields["reactions"] = available.map(Value.list) ?? .null
        frame.fields["statusDefaults"] = frame.files(defaultFiles)
        frame.fields["recentStatus"] = frame.recentStatuses(lists.media["recentStatus"], isDefault: { isDefaultStatusesPackId($0.emojiReference) })
        frame.fields["featuredStatus"] = frame.files((lists.media["featuredStatus"] ?? []).map { $0.media._parse() })
        frame.fields["statusSearch"] = frame.files(statuses)
        frame.fields["gifts"] = frame.collectibles(lists.gifts)
        frame.fields["expirationDate"] = expirationDate.map { Value.int(Int($0)) } ?? .null
        frame.fields["peerIsPremium"] = .bool(peer?.isPremium == true)
        let shown = ownPacks + featured
        frame.add(shown)
        let (values, candidates) = records.update(shown)
        frame.fields["packs"] = .list(values)
        frame.candidates = candidates
        return frame
    }

    private func dropLookups() {
        frame = EmojiesFrame()
        foundFrame = EmojiesFrame()
        hostItems = [:]
        pickerFrames.reset()
        fileResolver.reset()
        hostedPool = [:]
        hostedPoolOrder = []
        hostedEvictionCursor = 0
    }

    private func found(_ tokens: Set<String>, _ installed: [StickerPackItem], _ files: [TelegramMediaFile], _ sets: FoundStickerSets) -> [String: Value] {
        var next = EmojiesFrame()
        let attached = frame.candidates.compactMap { tokens.isDisjoint(with: $0.1) ? nil : $0.0 }
        let local = (attached + installed).filter { !rules.templateOnly || $0.file.isCustomTemplateEmoji }
        let result = ["items": next.files(files), "local": next.list(local.map(EmojiesItem.init))].merging(next.found(sets)) { $1 }
        foundFrame = next
        return result
    }

    private func value(_ frame: EmojiesFrame, _ host: Host) -> Value {
        self.frame = frame
        var fields = frame.fields
        if segments == nil, let glyphs = frame.glyphs {
            segments = .list(glyphs.map { segment, glyphs in
                ["id": .int(segment), "glyphs": .list(glyphs.filter { staticEmojiFilter?($0) ?? true }.map(Value.string))]
            })
        }
        if mode == .forumTopic {
            let item = EmojiesItem(file: TopicIcon.file(title: host.topicTitle, iconColor: host.topicColor))
            hostItems[item.fileId] = item
            fields["topicIcon"] = item.record()
        }
        var debugFocusFilter = false
        #if DEBUG
        if #available(macOS 13, *) { debugFocusFilter = true }
        #endif
        return .record(LoomRecord(fields.merging([
            "ready": .bool(frame.ready),
            "mode": .string(mode.rawValue),
            "isPremium": .bool(fields["peerIsPremium"] == .bool(true) || ignorePremium),
            "userIsPremium": .bool(context.isPremium),
            "ignorePremium": .bool(ignorePremium),
            "isSelfChat": .bool(host.isSelfChat),
            "isGlass": .bool(isGlass),
            "showsGlassSurface": .bool(glassSurface),
            "dark": .bool(host.isDark),
            "customTint": customTint.map(Value.string) ?? .null,
            "bottomInset": .double(Double(bottomInset)),
            "canDrag": .bool(host.canDrag),
            "canSendLarge": .bool(host.canSendLarge),
            "debugFocusFilter": .bool(debugFocusFilter),
            "segments": segments ?? .list([]),
            "timestamp": .int(Int(context.timestamp)),
        ]) { $1 }))
    }
}

enum PanelStatusClear {
    static func file(icon: String, tint: PlatformColor?) -> TelegramMediaFile {
        TelegramMediaFile(fileId: .init(namespace: 0, id: 0), partialReference: nil,
                          resource: LocalBundleResource(name: icon, ext: "", color: tint ?? theme.colors.accent),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil,
                          attributes: [], alternativeRepresentations: [])
    }
}

private struct EmojiesPlayback {
    struct Visibility {
        let release: Bool
        let resume: Bool
        let layers: [Bool?]

        func layerPlayable(carriedInline: Bool = false, carriedPlayer: Bool = false) -> Bool? {
            layers[carriedPlayer ? 2 : (carriedInline ? 1 : 0)]
        }
    }

    private static let document = try? LoomScreenSource.bundled(id: "entertainment.picker.playback", bundle: .module).bundledDocument()
    private static let animations: [String: LottiePlayPolicy] = [
        "loop": .loop, "first": .framesCount(1), "once": .toEnd(from: 0), "last": .toEnd(from: .max)
    ]
    private static let playerStates: [String: LottiePlayerState] = [
        "playing": .playing, "initializing": .initializing, "failed": .failed, "stopped": .stoped, "finished": .finished
    ]
    private static let paused = Self(
        poolKey: "paused", standard: .framesCount(1), singleFrame: .framesCount(1), category: .toEnd(from: .max),
        viewport: Array(repeating: Visibility(release: true, resume: false, layers: [false, false, nil]), count: 2),
        settledStates: Array(playerStates.values)
    )

    let poolKey: String
    let standard: LottiePlayPolicy
    let singleFrame: LottiePlayPolicy
    let category: LottiePlayPolicy
    let viewport: [Visibility]
    let settledStates: [LottiePlayerState]

    static func load(mode: String) -> [Self] {
        let fallback = Array(repeating: paused, count: 2)
        guard let document else { return fallback }
        let runtime = LoomRule(document: document, trust: .app)
        guard let variants = runtime.run("loadEmojiPlayback", [.string(mode)], reading: "emojiPlaybackVariants")?.asList, variants.count == 2 else { return fallback }
        return variants.map { decode($0) ?? paused }
    }

    private static func decode(_ value: Value) -> Self? {
        guard case let .record(record) = value,
              let key = record["poolKey"]?.asString,
              let standard = record["standard"]?.asString.flatMap({ animations[$0] }),
              let singleFrame = record["singleFrame"]?.asString.flatMap({ animations[$0] }),
              let category = record["category"]?.asString.flatMap({ animations[$0] }),
              let viewport = record["visibility"]?.asList, viewport.count == 2,
              let settled = record["settled"]?.asList else { return nil }
        let states = viewport.compactMap { value -> Visibility? in
            guard case let .record(fields) = value, let layers = fields["layers"]?.asList, layers.count == 3 else { return nil }
            return Visibility(release: fields["release"] == .bool(true), resume: fields["resume"] == .bool(true),
                              layers: layers.map { $0 == .null ? nil : $0 == .bool(true) })
        }
        let settledStates = settled.compactMap { $0.asString.flatMap { playerStates[$0] } }
        guard states.count == 2, settledStates.count == settled.count else { return nil }
        return Self(poolKey: key, standard: standard, singleFrame: singleFrame, category: category, viewport: states, settledStates: settledStates)
    }

    func visibility(_ visible: Bool) -> Visibility {
        viewport[visible ? 1 : 0]
    }
}

private final class EmojiesHostedLayer: LoomSlotLayer {
    private var rootLayer: SimpleLayer?
    var nativeContent: LoomHostLayer {
        if let rootLayer { return rootLayer }
        let container = SimpleLayer()
        rootLayer = container
        return container
    }
    private let account: Account
    private let resolver: EmojiesFileResolver
    private let spec: EmojiesMediaSpec
    let playback: EmojiesPlayback
    private weak var view: PlatformHost?
    var isAttached: Bool { view != nil }
    private var sticker: InlineStickerItemLayer?
    private var stars: StarsEffectLayer?
    private var lastSize: CGSize = .zero
    private var installedTint: LoomColor?
    private var playable = false
    private let fetchDisposable = MetaDisposable()
    private let carriedPlayback = MetaDisposable()
    private var carriedPlayer: (any LottieFramePlayback)?
    private var carriedLayer: SimpleLayer?
    private var carriedInlineSticker = false

    var playsMedia: Bool { true }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        let visibility = playback.visibility(playable)
        if visibility.release { releaseCarriedPlayer() }
        if let next = visibility.layerPlayable(carriedInline: carriedInlineSticker, carriedPlayer: carriedPlayer != nil) {
            sticker?.isPlayable = next
        }
    }

    init(account: Account, resolver: EmojiesFileResolver, spec: EmojiesMediaSpec, playback: EmojiesPlayback) {
        self.account = account
        self.resolver = resolver
        self.spec = spec
        self.playback = playback
    }

    deinit {
        fetchDisposable.dispose()
        carriedPlayback.dispose()
    }

    func attached(to host: LoomHost?) {
        view = host as? PlatformHost
        sticker?.superview = view
    }

    func carry(_ source: StickerFrame, from start: CGRect, into slot: LoomHostLayer) -> ReactionCarry? {
        guard let sticker, stars == nil, let slot = slot.appKitLayer, source.playback != nil || source.layer is InlineStickerItemLayer,
              source.layer.superlayer != nil,
              !source.layer.bounds.isEmpty, !slot.bounds.isEmpty else { return nil }
        let carried = Hosts.current.mountFilling(source.layer, in: slot)
        let carry = ReactionCarry(layer: carried, start: start, end: carried.frame)
        sticker.isPlayable = false
        if let inline = source.layer as? InlineStickerItemLayer {
            sticker.removeFromSuperlayer()
            rootLayer = carried
            self.sticker = inline
            carriedInlineSticker = true
            inline.superview = view as? PlatformHost
            DispatchQueue.main.async { [weak self, weak inline] in
                guard let self, let inline, self.sticker === inline else { return }
                inline.isPlayable = self.playback.visibility(self.playable).layerPlayable(carriedInline: true)
            }
        } else if let player = source.playback {
            sticker.opacity = 0
            carriedPlayer = player
            carriedLayer = carried
            DispatchQueue.main.asyncAfter(deadline: .now() + ReactionPickerReveal.duration) { [weak self, weak player] in
                guard let self, let player, self.carriedPlayer === player else { return }
                let settled = self.playback.settledStates
                self.carriedPlayback.set((player.state
                    |> filter { settled.contains($0) }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak self] _ in
                    self?.resumePickerPlayback()
                }))
            }
        }
        return carry
    }

    private func resumePickerPlayback() {
        guard let sticker, playback.visibility(playable).resume else {
            releaseCarriedPlayer()
            return
        }
        sticker.contentDidUpdate = { [weak self] _ in self?.releaseCarriedPlayer() }
        sticker.isPlayable = true
    }

    private func releaseCarriedPlayer() {
        guard let carriedLayer else { return }
        withoutLayerActions {
            sticker?.contentDidUpdate = nil
            sticker?.opacity = 1
            carriedLayer.removeFromSuperlayer()
            self.carriedLayer = nil
            carriedPlayer = nil
            carriedPlayback.set(nil)
        }
    }

    func updateSlot(_ element: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        updateSlot(element, size: size, theme: theme)
    }

    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, theme: LoomTheme) {
        let color = theme.color(slot.foreground, default: "text")
        guard size.width > 0, size.height > 0, lastSize != size || installedTint != color else { return }
        lastSize = size
        installedTint = color
        releaseCarriedPlayer()
        carriedInlineSticker = false
        let previousFile = sticker?.file
        if sticker !== rootLayer { sticker?.removeFromSuperlayer() }
        sticker = nil
        stars?.layer.removeFromSuperlayer()
        stars = nil
        fetchDisposable.set(nil)
        guard case let .item(item, collectible) = spec.kind else { return }
        if let file = previousFile ?? resolver.file(for: item) {
            install(file: file, tint: color, collectible: collectible, size: size)
        } else {
            fetchDisposable.set(resolver.resolve(item) { [weak self] file in
                guard let self, self.lastSize == size, self.installedTint == color, self.sticker == nil else { return }
                withoutLayerActions { self.install(file: file, tint: color, collectible: collectible, size: size) }
            })
        }
    }

    private func install(file: TelegramMediaFile, tint: LoomColor, collectible: Bool, size: CGSize) {
        let collectibleColor = collectible ? tint : nil
        let current = InlineStickerItemLayer(
            account: account,
            file: file,
            size: size,
            playPolicy: playback.standard,
            tint: tint,
            uniqueStarTint: collectibleColor,
            fetchMode: .whileVisible
        )
        if let collectibleColor {
            let side = floor(size.width * 1.25)
            let starsLayer = StarsEffectLayer(color: collectibleColor, size: CGSize(width: side, height: side), frame: CGRect(origin: .zero, size: size))
            layer.insertSublayer(starsLayer.layer, at: 0)
            stars = starsLayer
        }
        attach(current, size: size)
    }

    private func attach(_ current: InlineStickerItemLayer, size: CGSize) {
        current.superview = view as? PlatformHost
        current.frame = CGRect(origin: .zero, size: size)
        current.masksToBounds = true
        current.isVisibleForFetching = true
        current.isPlayable = playback.visibility(playable).layerPlayable()
        if stars != nil {
            layer.addSublayer(current)
        } else {
            if let rootLayer { rootLayer.superlayer?.replaceSublayer(rootLayer, with: current) }
            rootLayer = current
        }
        sticker = current
    }
}
