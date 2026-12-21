import Cocoa
import LoomAppKit; import Colors; import ColorEquality
import SwiftSignalKit
import TelegramCore
import Postbox
import FoundationUtils
import ObjcUtils
import LoomTelegram
import ChatHistoryModel
import InlineStickerLayer
import LoomUI
import FeatureNavigation
import InputDataUI
import InputTextView
import InAppSettings
import LoomCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaImages
import TelegramMedia


extension MediaArea {
    var kind: String {
        switch self {
        case .venue: return "venue"
        case .channelMessage: return "channelMessage"
        case .link: return "link"
        case .starGift: return "starGift"
        case .reaction: return "reaction"
        case .weather: return "weather"
        }
    }
}

final class StoryViewerPageControl: StoryHostedView<View>, LoomHostFramedControl {
    static let prefix = "storyViewer:page:"
    let key: String
    let list: StoryListView
    var onSlot: ((NSSize) -> Void)?
    private(set) var slot: CGRect = .zero
    var dragOffset: CGFloat = 0

    init(key: String, list: StoryListView) {
        self.key = key
        self.list = list
        super.init(view: list.container)
    }

    func slotChanged(_ frame: CGRect) {
        slot = frame
        list.place(frame.offsetBy(dx: 0, dy: dragOffset))
        onSlot?(frame.size)
    }
}

enum StoryStagePlacement {
    static let document = try? LoomScreenSource.bundled(id: "stories.viewer.stage", bundle: .module).bundledDocument()

    static func rect(_ value: Value?) -> CGRect? {
        guard case let .record(rect)? = value, let x = rect["x"]?.asDouble, let y = rect["y"]?.asDouble,
              let w = rect["w"]?.asDouble, let h = rect["h"]?.asDouble else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

final class StoryListView {
    private lazy var stageLayout = StoryStagePlacement.document.map { LoomRuntime(document: $0, trust: .app) }
    var motionHost: (() -> LoomView?)?

    fileprivate let ready: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    var getReady: Signal<Bool, NoError> { ready.get() |> filter { $0 } |> take(1) }

    var storyId: AnyHashable? { entry?.item.storyItem.id }
    var story: StoryContentItem? { entry?.item }
    var id: PeerId? { entry?.peer.id }
    var textResponder: NSResponder? { inputView?.input }
    var inputTextView: InputEditingSession? { inputView?.text }
    var hasInput: Bool { textResponder != nil }

    private var entry: StoryContentContextState.FocusedSlice?
    private var streamMessages: StoryStreamMessages?
    private var current: StoryLayoutView? {
        didSet {
            oldValue?.magnify?.onMagnify = nil
            chrome?.magnifyTarget = current?.magnify
            if let magnify = current?.magnify {
                self.arguments?.interaction.updateMagnify(magnify.magnify)
                magnify.onMagnify = { [weak self] value in
                    self?.arguments?.interaction.updateMagnify(value)
                }
            } else {
                arguments?.interaction.updateMagnify(1.0)
            }
        }
    }
    private var arguments: StoryArguments?
    private var context: (any AccountContextProtocol)?
    private var chrome: StoryChromeView?

    func setMenuPending(_ pending: Bool) {
        chrome?.put("menuPending", .bool(pending))
        chrome?.commit()
    }
    private var musicFile: TelegramMediaFile?
    private var seekPaused = false
    private var interactiveMedias = View(frame: .zero)
    private(set) var inputView: StoryInputBar?
    let container = View()
    private let presentationDisposable = MetaDisposable()
    private(set) var frame: NSRect
    private(set) var containerBox: CGRect = .zero
    fileprivate var stageSurface: LoomEmbeddedScreen?

    static func routeStageHits(in view: LoomView?, pages: @escaping () -> [StoryListView], passes: @escaping (NSPoint) -> Bool) {
        guard let view, view.hostHitTest == nil else { return }
        view.hostHitTest = { [weak view] point, resolve in
            guard let view else { return resolve() }
            let windowPoint = view.superview?.convert(point, to: nil) ?? point
            var hit = resolve()
            if hit == nil || hit === view, let surfaceHit = pages().lazy.compactMap({ $0.stageSurface?.view.hitTest($0.container.convert(windowPoint, from: nil)) }).first {
                hit = surfaceHit
            }
            guard let found = hit, found !== view, pages().contains(where: { found.isDescendant(of: $0.container) }), passes(windowPoint) else { return hit }
            return view
        }
    }

    func place(_ frame: NSRect) {
        let resized = frame.size != self.frame.size
        self.frame = frame
        if resized { updateLayout(size: frame.size, transition: .immediate) } else { move(to: frame.origin, animated: false) }
    }

    func move(to origin: NSPoint, animated: Bool) {
        frame.origin = origin
        let target = NSPoint(x: origin.x + containerBox.minX, y: origin.y + containerBox.minY)
        if animated { container._change(pos: target, animated: true) } else { container.setFrameOrigin(target) }
    }

    private var surfaceFrame: NSRect {
        NSRect(x: -containerBox.minX, y: -containerBox.minY, width: frame.width, height: frame.height)
    }

    func overlaySurface() -> LoomView? {
        if let view = stageSurface?.view { return view }
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
              let screen = LoomEmbeddedScreen(.bundled(id: "stories.viewer.stage", bundle: .module), environment: environment, account: nil, frame: surfaceFrame) else { return nil }
        screen.view.passesThroughUnpainted = true
        screen.view.layer?.masksToBounds = false
        container.addSubview(screen.view)
        stageSurface = screen
        return screen.view
    }

    func addOverlay(_ overlay: View) {
        overlaySurface()?.addSubview(overlay)
    }

    func setArguments(_ arguments: StoryArguments?) {
        presentationDisposable.set(nil)
        self.arguments = arguments
        guard let interaction = arguments?.interaction else { return }
        var previous = interaction.presentation
        presentationDisposable.set((interaction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
            let oldValue = previous
            previous = update.value
            guard update.value != oldValue else { return }
            self?.applyStoryState(update.value, previous: oldValue, animated: update.animated)
        }))
    }

    init(frame frameRect: NSRect) {
        frame = frameRect
        container.layer?.masksToBounds = false
        interactiveMedias.layer?.masksToBounds = false
        container.addSubview(interactiveMedias)
        interactiveMedias.isEventLess = true
    }

    private func stagePlacement(_ size: CGSize, input: StoryInputKind?, wide: Bool, recording: Bool) -> (container: CGRect, media: CGRect, input: CGRect)? {
        let media = StoryLayoutView.size
        let measurements: Value = .record([
            "frameWidth": .double(frame.width), "frameHeight": .double(frame.height), "pixelScale": .double(container.backingScaleFactor),
            "layoutWidth": .double(size.width), "layoutHeight": .double(size.height), "input": .string(input?.rawValue ?? ""), "windowWidth": .double(Double(container.window?.frame.width ?? frame.width)),
            "mediaWidth": .double(media.width), "mediaHeight": .double(media.height), "wide": .bool(wide), "recording": .bool(recording),
        ])
        guard let stageLayout, stageLayout.handle("placeContent", [measurements]),
              case let .record(placement)? = stageLayout.value(of: "contentPlacement"),
              let container = StoryStagePlacement.rect(placement["container"]),
              let media = StoryStagePlacement.rect(placement["media"]),
              let bar = StoryStagePlacement.rect(placement["input"]) else { return nil }
        return (container, media, bar)
    }

    private func aspectSize() -> NSSize {
        stagePlacement(frame.size, input: nil, wide: false, recording: false)?.media.size ?? .zero
    }

    func reactionOverlayFrame() -> CGRect? {
        guard let stageLayout, stageLayout.handle("placeReaction", [.double(frame.width), .double(frame.height)]) else { return nil }
        return StoryStagePlacement.rect(stageLayout.value(of: "reactionPlacement"))
    }

    private func showStoryMenu(event: NSEvent, anchor control: LoomPresentationHost) {
        guard let arguments, let story, let peer = story.peer else { return }
        if peer.isService {
            if let plan = arguments.actions?.storyContextMenu(story) { StoryViewerLoomMenus.show(plan, event: event, for: control) }
            return
        }
        let window: Signal<Window?, NoError> = story.peerId == arguments.context.peerId ? .single(nil) : (storyReactionsWindow(
            context: arguments.context, peerId: peer.id, react: arguments.actions?.makeLikeAction() ?? { _ in },
            onClose: {}, selectedItems: selectedStoryReactions(story.storyItem.myReaction)
        ) |> deliverOnMainQueue)
        _ = window.start(next: { [weak arguments] panel in
            guard let plan = arguments?.actions?.storyContextMenu(story) else { return }
            StoryViewerLoomMenus.show(plan, event: event, for: control, topWindow: panel)
        })
    }

    func showMediaAreaViewer(_ mediaArea: MediaArea) {
        let c = mediaArea.coordinates
        guard let chrome, let event = chrome.currentEvent, let stageLayout,
              stageLayout.handle("placeAreaMenu", [.double(chrome.bounds.width), .double(chrome.bounds.height), .double(c.x), .double(c.y), .double(c.height)]),
              let rect = StoryStagePlacement.rect(stageLayout.value(of: "areaMenuPlacement")) else { return }
        let anchor = chrome.areaAnchor(rect)
        var data: [String: Value] = ["kind": .string(mediaArea.kind)]
        if case let .link(_, url) = mediaArea { data["url"] = .string(url) }
        let items = LoomMenuHost.items(StoryViewerLoomMenus.name, bundle: .module, data: .record(LoomRecord(data)), handler: "area") { [weak self] id in
            if id.text == "open" { self?.arguments?.actions?.invokeMediaArea(mediaArea) }
        }
        guard !items.isEmpty else { return }
        chrome.handle("areaMenu", [.bool(true)])
        LoomMenuHost.present(items, event: event, for: anchor, presentation: darkAppearance.colors) { menu in
            menu.name = StoryViewerLoomMenus.name
            menu.options.onClose = { [weak self] in self?.arguments?.actions?.deactivateMediaArea() }
        }
    }

    func hideMediaAreaViewer() {
        chrome?.handle("areaMenu", [.bool(false)])
    }

    private func syncChromeShade() {
        chrome?.setShade(hasPrev: entry?.previousItemId != nil, hasNext: entry?.nextItemId != nil)
    }

    private func installChrome(context: any AccountContextProtocol) {
        guard chrome == nil, let view = StoryChromeView(context: context) else { return }
        view.onEvent = { [weak self] in self?.handleChromeEvent($0, $1) }
        view.magnifyTarget = current?.magnify
        view.yieldsSurface = { [weak self] point in self?.streamMessages?.screen.view.hitTest(point) != nil }
        view.view.onWindowChange = { [weak self] change in
            guard let self, case .attachment(.some) = change, self.morph == nil else { return }
            self.updateLayout(size: self.frame.size, transition: .immediate)
            if self.pendingMorphSource != nil {
                DispatchQueue.main.async { [weak self] in self?.startPendingMorph() }
            }
        }
        chrome = view
        interactiveMedias.addSubview(view.view)
    }

    private func syncChromeHeader(animated: Bool) {
        guard let chrome else { return }
        guard let context, let arguments, let entry else { chrome.setHeader(nil, animated: animated); return }
        let p = arguments.interaction.presentation
        let story = entry.item
        let item = story.storyItem
        let peer = (story.itemPeer ?? entry.peer)._asPeer()
        chrome.avatars.update([peer])
        if case let .known(forward, _, _)? = item.forwardInfo { chrome.avatars.update([forward._asPeer()]) }
        if let author = item.author { chrome.avatars.update([author._asPeer()]) }
        let repost = item.forwardInfo.map(StoryChromeRepostContent.init)
        let ring = theme.colors.parent.isMonochrome ? NSColor.white : NSColor(rgb: 0xFF3777)
        let facts: LoomRecord = [
            "peerId": .string(String(peer.id.toInt64())), "title": .string(peer.displayTitle), "isSelf": .bool(context.peerId == entry.peer.id),
            "hasItemPeer": .bool(story.itemPeer != nil), "hasDay": .bool(story.dayCounters != nil),
            "position": story.position.map { .int(Int($0)) } ?? .null, "total": .int(Int(entry.totalCount)),
            "date": .string(item.expirationTimestamp < context.timestamp ? stringForFullDate(timestamp: item.timestamp) : DateUtils.string(forRelativeLastSeen: item.timestamp)),
            "edited": .bool(item.isEdited), "broadcasting": .bool(p.mediaCall != nil),
            "watchers": p.mediaCall?.members.map { .int(Int($0.totalCount)) } ?? .null,
            "isBot": .bool(entry.peer._asPeer().isBot), "isLive": .bool(item.isLiveStream),
            "ringColor": .string(LoomColorHex.clampedSRGB(ring, omittingOpaqueAlpha: true)),
            "repostName": repost.map { .string($0.name) } ?? .null, "repostId": repost?.storyId.map { .string(String($0.peerId.toInt64())) } ?? .null,
            "authorName": item.author.map { .string($0._asPeer().compactDisplayTitle) } ?? .null,
            "authorId": item.author.map { .string(String($0.id.toInt64())) } ?? .null,
            "canMute": .bool(arguments.interaction.canBeMuted(item)), "closeFriends": .bool(item.isCloseFriends),
            "selectedContacts": .bool(item.isSelectedContacts), "contacts": .bool(item.isContacts)
        ]
        chrome.setHeader(facts, animated: animated)
        syncChromeMute(isMuted: p.isMuted, volume: p.volume)
    }

    private func syncChromeMute(isMuted: Bool, volume: Float) {
        guard let story, let arguments else { return }
        chrome?.setMute(noSound: arguments.interaction.hasNoSound(story.storyItem), silent: isMuted || volume == 0)
    }

    private func handleChromeEvent(_ name: String, _ values: [Value]) {
        switch name {
        case "seekStart":
            arguments?.interaction.update { $0.isSeeking = true }
            if case .playing = current?.state { seekPaused = true; current?.pause() } else { seekPaused = false }
        case "seek":
            if let value = values.first?.asDouble { current?.seek(toProgress: value) }
        case "seekFinish":
            arguments?.interaction.update { $0.isSeeking = false }
            if case .paused = current?.state, seekPaused { current?.play() }
            seekPaused = false
        case "pauseOverlay": resetInputView()
        case "pauseOverlayEnded":
            let transition: ContainedViewLayoutTransition = values.first?.isTruthy == true ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            updateLayout(size: frame.size, transition: transition)
        case "author":
            if let peerId = story?.peer?.id { arguments?.actions?.openPeerInfo(peerId, chrome?.headerAnchor(values.first)) }
        case "date":
            if let id = values.first?.asString.flatMap(Int64.init) { arguments?.actions?.openChat(PeerId(id), nil, nil) }
        case "mute": arguments?.interaction.toggleMuted()
        case "noSound": arguments?.actions?.showTooltipText(L.story.controlsVideoNoSound, "menu_speaker_muted")
        case "volume":
            if let event = chrome?.currentEvent, let anchor = chrome?.headerAnchor(values.first) {
                let menu = StoryVolumeLoomMenu.make(volume: FastSettings.volumeStoryRate) { [weak self] in self?.arguments?.interaction.setVolume($0) }
                LoomMenuHost.present(menu, event: event, for: anchor)
            }
        case "more":
            if let event = chrome?.currentEvent, let anchor = chrome?.headerAnchor(values.first), let story, let plan = arguments?.actions?.storyContextMenu(story) {
                StoryViewerLoomMenus.show(plan, event: event, for: anchor)
            }
        case "privacy":
            if let story, let arguments, chrome != nil {
                if story.peerId != arguments.context.peerId { arguments.actions?.showFriendsTooltip(story) } else { arguments.actions?.setupPrivacy(story) }
            }
        case "area":
            if let index = values.first?.asInt, let rect = StoryStagePlacement.rect(values.last) { playChromeArea(index, rect: rect) }
        case "music": showMusicMenu(anchor: chrome?.headerAnchor(values.first))
        case "captionToggle":
            if let revealed = chrome?.captionState.revealed {
                arguments?.interaction.update { $0.readingText = !revealed; $0.isSpacePaused = false }
            }
        case "repost": openChromeRepost()
        case "rightDown":
            if let chrome, let event = chrome.currentEvent { showStoryMenu(event: event, anchor: chrome.surfaceAnchor()) }
        case "down": arguments?.down()
        case "up": arguments?.up()
        case "longDown": arguments?.longDown()
        case "prev": arguments?.actions?.prevStory()
        case "next": arguments?.actions?.nextStory()
        case "mediaArea":
            if let index = values.first?.asInt, let areas = story?.storyItem.mediaAreas, areas.indices.contains(index) {
                arguments?.actions?.activateMediaArea(areas[index])
            }
        default: break
        }
    }

    func resetInputView() {
        inputView?.resetInputView()
        arguments?.interaction.update { $0.hasReactions = false }
    }

    private func applyStoryState(_ value: StoryInteraction.State, previous oldValue: StoryInteraction.State, animated: Bool) {
        guard let context = arguments?.context else { return }
        let isPaused: Bool
        if let current, current.mediaId == value.focusedStoryId, !value.isPaused {
            current.play()
            isPaused = false
        } else {
            current?.pause()
            isPaused = true
        }
        if oldValue.isMuted != value.isMuted { value.isMuted ? current?.mute() : current?.unmute() }
        if oldValue.volume != value.volume { current?.setVolume(value.volume) }
        syncChromeMute(isMuted: value.isMuted, volume: value.volume)
        if oldValue.readingText != value.readingText, let story = current?.story {
            updateText(story, revealed: value.readingText, animated: animated)
        }
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        if value.inputRecording != oldValue.inputRecording { updateLayout(size: frame.size, transition: transition) }
        applyMessages(value, animated: animated)
        if let groupId = entry?.peer.id {
            if let curInput = value.inputs[groupId], let prevInput = oldValue.inputs[groupId] {
                inputView?.updateInputText(curInput, prevState: prevInput)
            }
            inputView?.updateState(value, animated: animated)
        }
        chrome?.handle("playbackPresentation", [.record([
            "paused": .bool(isPaused), "hasMedia": .bool(current != nil), "currentPeer": .bool(entry?.peer.id == value.entryId),
            "wideInput": .bool(value.wideInput), "recording": .bool(value.inputRecording != nil), "reactions": .bool(value.hasReactions),
            "hold": .bool(value.longDown), "magnified": .bool(value.magnified),
            "animated": .bool(animated),
        ])])
        syncChromeShade()
        DispatchQueue.main.async { [weak self] in self?.syncChromeHeader(animated: false) }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let morph, morph.phase == .opening, size != morphLayoutSize { morph.finish() }
        let presentation = arguments?.interaction.presentation
        if let placement = stagePlacement(size, input: inputView?.kind,
                                          wide: presentation?.wideInput == true, recording: presentation?.inputRecording != nil) {
            containerBox = placement.container
            transition.updateFrame(view: container, frame: placement.container.offsetBy(dx: frame.minX, dy: frame.minY))
            if let surface = stageSurface?.view { transition.updateFrame(view: surface, frame: surfaceFrame) }
            if let inputView, inputView.window != nil, placement.input.height > 0 {
                transition.updateFrame(view: inputView.view, frame: placement.input)
            }
            if let current, interactiveMedias.superview == container {
                transition.updateFrame(view: interactiveMedias, frame: placement.media)
                current.magnify?.contentSize = placement.media.size
                for sub in [current.surface] + (chrome.map { [$0.view] } ?? []) {
                    transition.updateFrame(view: sub, frame: placement.media.size.bounds)
                }
                chrome?.layout()
            }
        }
        inputView?.updateInputState(animated: transition.isAnimated)
    }
    
    private var morph: StoryMorphTransition?
    private var pendingMorphSource: NSView?
    private var morphLayoutSize: NSSize = .zero

    static var reduceMotion: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-StoryMorphReduceMotion") { return true }
        #endif
        return Platform.current.accessibility.reduceMotion
    }

    private var morphChrome: (NSView) -> Bool { { [weak self] in $0 !== self?.current?.surface && $0 !== self?.displayedMedia?.surface } }
    private func setMorphInTransition(_ value: Bool) { arguments?.interaction.update { $0._inTransition = value } }
    private func withoutTransactionActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func selectMorphSource(_ slot: ObjectIdentifier?) {
        guard let slot, let root = (container.window ?? context?.window)?.contentView else { pendingMorphSource = nil; return }
        var stack = [root]
        while let candidate = stack.last, ObjectIdentifier(candidate) != slot {
            stack.removeLast()
            stack.append(contentsOf: candidate.subviews)
        }
        pendingMorphSource = stack.last
    }

    func animateAppearing(from slot: ObjectIdentifier?) {
        morph?.finish()
        guard !StoryListView.reduceMotion else { return }
        selectMorphSource(slot)
        guard pendingMorphSource != nil else { animateAppearingWithoutSource(); return }
        withoutTransactionActions { interactiveMedias.alphaValue = 0 }
        if container.window != nil { startPendingMorph() }
    }

    private func startPendingMorph() {
        guard let control = pendingMorphSource, let window = container.window else { return }
        pendingMorphSource = nil
        window.contentView?.layoutSubtreeIfNeeded()
        morphLayoutSize = frame.size
        setMorphInTransition(true)
        guard let morph = StoryMorphTransition.open(content: interactiveMedias, from: control, targetRadius: 10, chrome: morphChrome, restore: { [weak self] in self?.restoreMorphContent() }) else {
            setMorphInTransition(false)
            withoutTransactionActions { interactiveMedias.alphaValue = 1 }
            animateAppearingWithoutSource()
            return
        }
        self.morph = morph
        morph.onPhaseCompleted = { [weak self, weak morph] phase in
            guard let self, let morph, self.morph === morph, phase == .open else { return }
            self.morph = nil
            self.setMorphInTransition(false)
        }
        inputView?.animateAppearing()
    }

    private func animateAppearingWithoutSource() {
        guard let host = motionHost?(), host.handle("pageAppear") else { return }
        host.mirrorKeyframes(of: "page.appear", onto: container)
    }

    private func restoreMorphContent() {
        withoutTransactionActions {
            if let first = container.subviews.first { container.addSubview(interactiveMedias, positioned: .below, relativeTo: first) }
            else { container.addSubview(interactiveMedias) }
            interactiveMedias.alphaValue = 1
            updateLayout(size: frame.size, transition: .immediate)
        }
    }

    func animateDisappearing(to slot: ObjectIdentifier?) {
        selectMorphSource(slot)
        let control = pendingMorphSource
        pendingMorphSource = nil
        if let morph {
            switch morph.phase {
            case .opening: morph.close(to: control, completion: {}); return
            case .closing: return
            case .open, .closed: self.morph = nil
            }
        }
        guard !StoryListView.reduceMotion, container.window != nil, interactiveMedias.superview === container else { return }
        morph = StoryMorphTransition.close(content: interactiveMedias, to: control, targetRadius: 10, chrome: morphChrome, completion: {})
    }

    func zoomIn() { current?.magnify?.zoomIn() }
    func zoomOut() { current?.magnify?.zoomOut() }

    func update(context: any AccountContextProtocol, entry: StoryContentContextState.FocusedSlice?) {
        if self.entry?.mediaId != entry?.mediaId { setMenuPending(false) }
        self.context = context
        self.entry = entry
        installChrome(context: context)
        chrome?.view.isHidden = entry == nil
        guard let arguments else { return }

        guard let entry else {
            current?.surface.removeFromSuperview()
            displayedMedia?.surface.removeFromSuperview()
            displayedMedia = nil
            let current = StoryLayoutView(frame: aspectSize().bounds)
            self.current = current
            addMedia(current)
            updateLayout(size: frame.size, transition: .immediate)
            return
        }

        let batchedChrome = chrome
        batchedChrome?.beginBatchUpdates()
        defer { batchedChrome?.endBatchUpdates() }
        syncChromeShade()

        let totalCount = entry.item.dayCounters?.totalCount ?? entry.totalCount
        let sameStory = current.map { $0.mediaId == entry.mediaId && $0.isHighQuality == entry.additionalPeerData.preferHighQualityStories } ?? false
        chrome?.handle("storyCount", [.int(totalCount), .bool(sameStory)])

        let peer = entry.peer._asPeer()
        if inputView == nil, let stageLayout, stageLayout.handle("selectInput", [.record([
            "live": .bool(entry.item.storyItem.isLiveStream), "bot": .bool(peer.isBot), "channel": .bool(peer is TelegramChannel),
            "supergroup": .bool(peer.isSupergroup), "service": .bool(entry.peer.isService), "premiumRequired": .bool(entry.additionalPeerData.premiumRequired),
            "premium": .bool(arguments.context.isPremium), "mine": .bool(entry.peer.id == arguments.context.peerId)
        ])]), case let .string(tag)? = stageLayout.value(of: "inputKind"), let kind = StoryInputKind(rawValue: tag),
           let inputView = StoryInputBar(kind: kind, frame: NSMakeRect(0, 0, aspectSize().width, 50)) {
            self.inputView = inputView
            if let surface = stageSurface?.view { container.addSubview(inputView.view, positioned: .below, relativeTo: surface) } else { container.addSubview(inputView.view) }
            inputView.installInputStateUpdate({ [weak self] state in
                if state == .focus { self?.arguments?.inputFocus() } else { self?.arguments?.inputUnfocus() }
                if let self { self.updateLayout(size: self.frame.size, transition: .animated(duration: 0.2, curve: .easeOut)) }
            })
            inputView.update(entry.item, animated: false)
            inputView.setArguments(arguments, groupId: entry.peer.id)
        }

        if let current, current.mediaId == entry.mediaId {
            if current.isHighQuality != entry.additionalPeerData.preferHighQualityStories {
                redraw()
            } else {
                updateStoryState(current.state)
                syncChromeHeader(animated: true)
                inputView?.update(entry.item, animated: true)
                syncChromeAreas(animated: true)
            }
        } else {
            redraw()
            syncChromeAreas(animated: false)
        }
    }
    
    private let disposable = MetaDisposable()
    private var displayedMedia: StoryLayoutView?

    func revealWhenReady(_ current: StoryLayoutView, replacing previous: StoryLayoutView?) {
        disposable.set(nil)
        if previous !== displayedMedia {
            previous?.surface.removeFromSuperview()
        }
        disposable.set(current.getReady.start(next: { [weak self, weak current] _ in
            guard let self, let current else { return }
            self.displayedMedia?.surface.removeFromSuperview()
            self.displayedMedia = current
            current.surface.layer?.backgroundColor = NSColor.black.cgColor
        }))
    }

    func redraw() {
        guard let context, let arguments, let entry else { return }
        let batchedChrome = chrome
        batchedChrome?.beginBatchUpdates()
        defer { batchedChrome?.endBatchUpdates() }

        let mediaPeer = entry.mediaPeer
        let previous = current
        let current = StoryLayoutView.makeView(for: entry.item.storyItem, isHighQuality: entry.additionalPeerData.preferHighQualityStories, peerId: mediaPeer.id, peer: mediaPeer._asPeer(), context: context, frame: aspectSize().bounds, arguments: arguments)
        self.current = current
        firstPlayingState = true

        previous?.onStateUpdate = nil
        previous?.onLoading = nil
        previous?.disappear()
        if previous?.mediaId != entry.mediaId {
            chrome?.clearCaption()
            chrome?.setRepost(nil, arguments: nil)
        }

        addMedia(current)
        chrome?.put("unsupported", .bool(current.unsupported))
        syncChromeShade()
        applyMessages(arguments.interaction.presentation, animated: true)
        updateLayout(size: frame.size, transition: .immediate)
        syncChromeHeader(animated: false)
        arguments.interaction.flushPauses()

        current.onStateUpdate = { [weak self] in self?.updateStoryState($0) }
        current.onLoading = { [weak self] in self?.chrome?.setLoading($0) }
        chrome?.setLoading(current.loading)
        current.appear(isMuted: arguments.interaction.presentation.isMuted, volume: arguments.interaction.presentation.volume)
        updateStoryState(current.state)
        inputView?.update(entry.item, animated: false)
        updateText(entry.item.storyItem, revealed: false, animated: false)
        ready.set(true)
        revealWhenReady(current, replacing: previous)
        applyStoryState(arguments.interaction.presentation, previous: arguments.interaction.presentation, animated: false)
    }
    
    private func applyMessages(_ presentation: StoryInteraction.State, animated: Bool) {
        guard let state = presentation.mediaCall?.messages, !state.messages.isEmpty, let arguments else {
            if let streamMessages {
                performSubviewRemoval(streamMessages.screen.view, animated: animated, completed: { [streamMessages] _ in
                    withExtendedLifetime(streamMessages) {}
                })
                self.streamMessages = nil
            }
            return
        }
        if streamMessages == nil {
            let height = floorToScreenPixels(interactiveMedias.bounds.height / 2)
            let frame = NSMakeRect(0, height, interactiveMedias.bounds.width, height)
            guard let messages = StoryStreamMessages(frame: frame, arguments: arguments) else { return }
            streamMessages = messages
            if let chrome { interactiveMedias.addSubview(messages.screen.view, positioned: .below, relativeTo: chrome.view) } else { interactiveMedias.addSubview(messages.screen.view) }
            morph?.syncChrome([messages.screen.view])
        }
        streamMessages?.update(state: state, hidden: presentation.lastHideMessageId != nil, arguments: arguments, animated: animated)
    }

    private func addMedia(_ media: StoryLayoutView) {
        let top = displayedMedia?.surface
        interactiveMedias.addSubview(media.surface, positioned: top == nil ? .below : .above, relativeTo: top)
    }

    private func syncChromeAreas(animated: Bool) {
        guard let chrome = chrome, let arguments = self.arguments, let item = self.entry?.item.storyItem else {
            return
        }
        chrome.setAreas(item, key: "\(self.entry?.mediaPeer.id.toInt64() ?? 0).\(item.id)", reactions: arguments.interaction.presentation.reactions, animated: animated)
    }

    private func playChromeArea(_ index: Int, rect: CGRect) {
        guard let arguments, let chrome, let reaction = chrome.replayArea(index) else { return }
        arguments.actions?.like(reaction, arguments.interaction.presentation)
        playStoryReaction(reaction, context: arguments.context, in: interactiveMedias, below: streamMessages?.screen.view ?? chrome.view, rect: rect) { [weak self] in self?.morph?.syncChrome(layers: [$0]) }
    }

    private func openChromeRepost() {
        guard let story = story?.storyItem, let arguments, case let .known(peer, id, _) = story.forwardInfo else { return }
        let storyId = StoryId(peerId: peer.id, id: id)
        if storyId.id != 0 {
            arguments.actions?.openStory(storyId)
        } else {
            for case let .channelMessage(_, messageId) in story.mediaAreas {
                arguments.actions?.openChat(messageId.peerId, messageId, nil)
            }
        }
    }

    private func showMusicMenu(anchor: LoomPresentationHost?) {
        guard let file = self.musicFile, let context = self.context, let event = chrome?.currentEvent, let anchor else { return }
        let arguments = self.arguments
        var options = LoomMenuHost.Options()
        options.blocksParentInput = true
        LoomMenuHost.show("stories.music.menu", bundle: .module, data: [:], event: event, for: anchor, account: context, options: options) { [weak context, weak arguments] id in
            guard let context else { return }
            switch id {
            case "saved":
                _ = Sender.enqueue(message: .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []), context: context, peerId: context.peerId).start()
                arguments?.actions?.notice("musicSaved")
            case "profile":
                _ = context.engine.peers.addSavedMusic(file: .standalone(media: file)).start()
                arguments?.actions?.notice("musicAddedToProfile")
            default:
                break
            }
        }
    }

    private func updateText(_ story: EngineStoryItem, revealed: Bool, animated: Bool) {
        let hasText = (!story.text.isEmpty && !(story.media._asMedia() is TelegramMediaUnsupported)) || story.forwardInfo != nil
        if hasText, let chrome {
            chrome.setCaption(text: story.text, entities: story.entities, revealed: revealed, animated: animated, arguments: arguments)
            chrome.setRepost(story.forwardInfo.map(StoryChromeRepostContent.init), arguments: story.forwardInfo != nil ? arguments : nil)
        } else {
            chrome?.clearCaption()
            chrome?.setRepost(nil, arguments: nil)
        }
        musicFile = story.music?._asMedia() as? TelegramMediaFile
        let music = musicFile?.musicText
        chrome?.handle("setMusic", [music.map { .string($0.0) } ?? .null, .string(music?.1 ?? ""), musicFile?.fileName.map(Value.string) ?? .null])
    }

    private var firstPlayingState = true

    private func updateStoryState(_ state: StoryLayoutView.State) {
        guard let view = current, let entry else { return }
        switch state {
        case .playing:
            syncChromeProgress(view, entry: entry)
            if firstPlayingState { arguments?.actions?.markAsRead(entry.mediaPeer.id, entry.item.storyItem.id) }
            firstPlayingState = false
        case .finished:
            arguments?.actions?.nextStory()
        default:
            syncChromeProgress(view, entry: entry)
        }
    }

    private func syncChromeProgress(_ view: StoryLayoutView, entry: StoryContentContextState.FocusedSlice) {
        let clock: Value
        if case let .playing(status) = view.state {
            clock = LoomPlaybackClock.record(duration: view.duration, begin: status.generationTimestamp, offset: status.timestamp, speed: status.baseRate, seek: status.seekId)
        } else {
            clock = .null
        }
        chrome?.handle("playback", [.int(entry.item.dayCounters?.position ?? entry.item.position ?? 0), .bool(view is StoryVideoView),
                                    .double(view.duration), view.state.status.map { .double($0.timestamp) } ?? .null, .bool(view.state == .stream), clock])
    }

    var contentWidth: CGFloat { abs(aspectSize().width) }
    var storyBottom: CGFloat { current.map { 20 + $0.surface.frame.height } ?? containerBox.maxY }

    func restart() { current?.restart() }

    func showVoiceError() {
        if let peer = story?.peer?._asPeer() { inputView?.showActionError("voice", name: peer.compactDisplayTitle) }
    }
    func showShareError() { inputView?.showActionError("share") }

    deinit {
        disposable.dispose()
        current?.magnify?.onMagnify = nil
        presentationDisposable.dispose()
    }
}

private func playStoryReaction(_ reaction: MessageReaction.Reaction, context: any AccountContextProtocol, in container: NSView, below anchor: LoomView, rect areaRect: CGRect, joined: @escaping (CALayer) -> Void) {
    let size = NSMakeSize(areaRect.width * 3.0, areaRect.height * 3.0)
    var effectFileId: Int64?
    var effectFile: TelegramMediaFile?
    switch reaction {
    case let .custom(fileId):
        effectFileId = fileId
    case let .builtin(string):
        let reaction = context.reactions.available?.reactions.first(where: { $0.value.string.withoutColorizer == string.withoutColorizer })
        effectFile = reaction?.aroundAnimation?._parse()
    case .stars:
        break
    }
    DispatchQueue.main.async { [weak container, weak anchor] in
        guard let container else { return }
        if let effectFileId {
            guard let player = FeatureSceneEffectsHooks.makeCustomReactionEffectView(frame: NSMakeSize(size.width * 2, size.height * 2).bounds, context: context, fileId: effectFileId, onFinish: {}) else {
                return
            }
            player.frame = player.frame.size.centered(around: NSMakePoint(areaRect.midX, areaRect.midY))
            if let anchor, anchor.superview === container { container.addSubview(player, positioned: .below, relativeTo: anchor) } else { container.addSubview(player) }
            if let layer = player.layer { joined(layer) }
        } else if let effectFile {
            let player = InlineStickerItemLayer(account: context.account, file: effectFile, size: size, playPolicy: .playCount(1))
            player.superview = container
            player.isPlayable = true
            player.frame = size.centered(around: NSMakePoint(areaRect.midX, areaRect.midY))
            if let below = anchor?.layer, below.superlayer === container.layer { container.layer?.insertSublayer(player, below: below) } else { container.layer?.addSublayer(player) }
            joined(player)
            player.triggerOnState = (.finished, { [weak player] _ in
                player?.removeFromSuperlayer()
            })
        }
    }
}
