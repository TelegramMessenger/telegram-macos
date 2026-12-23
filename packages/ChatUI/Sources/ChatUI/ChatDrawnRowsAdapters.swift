import InputDataUI
import LoomAppKit
import Foundation
import TelegramMedia
import ChatCore
import ColorPalette
import ChatDrawnRows
import ChatHistoryModel
import PlatformServices
import HostedRows
import InputTextView
import LoomUI
import Postbox
import LoomCore; import Colors
import TelegramContext
import TelegramCore
import TelegramMediaPlayer
import TelegramTheme
import TelegramUtils

private let installChatDrawnRowsHooksOnce: Void = {
    ChatDrawnRowsBundle.overrideBundle = Bundle.module
    var hooks = ChatDrawnRowsHooks()
    hooks.isCompactMessageRow = ChatLoomHistoryList.isCompactMessageRow
    hooks.makeWidgetControl = ChatDrawnWidgetControl.make
    hooks.serviceMediaControl = ChatLoomDrawnService.mediaControl
    hooks.reactionsPresentation = { item, frame, images in
        guard let layout = ChatLoomDrawnReactions.layout(item) else { return nil }
        return ChatLoomDrawnReactions.presentation(layout, frame: frame, images: images)
    }
    hooks.makeAvatarControl = ChatLoomInlineAvatarControl.init(item:owner:key:size:)
    hooks.localStickerPolicy = { $0.parameters.playPolicy ?? .loop }
    hooks.makeStickerPlayer = { owner, key in ChatLoomDrawnStickerPlayer(owner: owner, key: key) }
    hooks.isLocationRow = { row in
        row is ChatCompactLocationItem
    }
    hooks.isInteractiveVideoContent = { file in
        ChatLayoutUtils.contentKind(for: file) == .interactive
    }
    hooks.makeVideoAutoplayPlayer = { config, surface in
        if config.mode == .autoplay, shouldUseChunkedVideoPlayer(file: config.reference.media) {
            return ChatVideoChunkedAutoplayPlayer(postbox: config.postbox, fileReference: config.reference, volume: 0.0, surface: surface)
        }
        return MediaPlayer(postbox: config.postbox, userLocation: config.reference.userLocation, userContentType: config.reference.userContentType,
                           reference: config.reference.resourceReference(config.reference.media.resource), streamable: config.file.isStreamable,
                           video: true, preferSoftwareDecoding: false, enableSound: false, volume: 0.0, fetchAutomatically: false)
    }
    hooks.musicFetchStatus = chatMusicFetchStatus
    hooks.showSingleTimeMedia = showSingleTimeMedia
    hooks.addPollWebpageMedia = { layout, frame, token, chrome in
        guard let media = layout as? WPMediaLayout else { return false }
        return ChatLoomDrawnWebpageMedia.add(media, rect: frame, token: token, to: &chrome)
    }
    hooks.addWebpage = ChatLoomDrawnWebpage.add(_:frame:message:host:scale:drawsPattern:to:)
    hooks.webpageMediaControl = ChatLoomDrawnWebpage.mediaControl(argument:host:size:)
    hooks.webpageStickerFile = ChatLoomDrawnWebpage.stickerFile(argument:host:)
    hooks.richTextMediaControl = ChatLoomDrawnRichText.mediaControl(argument:item:size:)
    hooks.isStaticStickerRow = { row in
        row is ChatCompactStickerItem
    }
    hooks.webpageLiveVideo = { layout, kind, index in
        switch kind {
        case "live":
            guard let media = layout as? WPMediaLayout, let image = media.media as? TelegramMediaImage, let video = image.video else { return nil }
            return (video, media.parent, media.context, media.parameters, nil, false, nil)
        case "video", "round":
            guard let media = layout as? WPMediaLayout, let video = media.media as? TelegramMediaFile, video.isVideo || video.isAnimated else { return nil }
            let parent = ChatLoomDrawnWebpageMedia.previewParent(media.parent)
            let automatic = !LockdownContentPolicy.restrictsAutomaticMedia && (media.parameters?.automaticDownloadFunc(parent) ?? false)
            return (video, parent, media.context, media.parameters, nil, automatic, media.parent.anyMedia as? TelegramMediaWebpage)
        case "gvideo":
            guard let article = layout as? WPArticleLayout, let group = article.groupLayout, let index, index < group.count,
                  index < article.parameters.count, let video = group.messages[index].media.first as? TelegramMediaFile, video.isVideo || video.isAnimated else { return nil }
            let parent = ChatLoomDrawnWebpageMedia.previewParent(article.parent.withUpdatedGroupingKey(group.messages[index].groupingKey))
            let parameters = article.parameters[index]
            let automatic = !LockdownContentPolicy.restrictsAutomaticMedia && parameters.automaticDownloadFunc(parent)
            return (video, parent, article.context, parameters, group.position(at: index), automatic, article.parent.anyMedia as? TelegramMediaWebpage)
        case "glive":
            guard let article = layout as? WPArticleLayout, let group = article.groupLayout, let index, index < group.count,
                  index < article.parameters.count, let image = group.messages[index].media.first as? TelegramMediaImage, let video = image.video else { return nil }
            let parent = article.parent.withUpdatedGroupingKey(group.messages[index].groupingKey)
            let parameters = article.parameters[index]
            let automatic = !LockdownContentPolicy.restrictsAutomaticMedia && parameters.automaticDownloadFunc(parent)
            return (video, parent, article.context, parameters, group.position(at: index), automatic, nil)
        default:
            return nil
        }
    }
    hooks.cardMediaControl = ChatLoomDrawnActivityMedia.control(token:item:size:)
    hooks.cardMediaLayer = { token, item in
        ChatLoomDrawnActivityMedia.layer(token: token, item: item) ?? ChatLoomDrawnActionMedia.layer(token: token, item: item)
    }
    hooks.republishCardKeys = { listStorage, keys in
        (listStorage as? ChatLoomHistoryList)?.republishDrawn(keys: keys)
    }
    hooks.richDocumentMediaConfig = ChatLoomDrawnRichText.mediaConfig
    hooks.isSelectableServiceItem = { item in
        item is ChatHistoryServiceRow || item is ChatCompactServiceCardItem
    }
    hooks.isStickerLocationRow = { item in
        guard let sticker = item as? ChatCompactStickerLocationRow else { return nil }
        return (sticker.stamp.maxX, sticker.contentTop)
    }
    hooks.modalBlocksContent = { window in (window as? Window).map(LoomModals.blocksContent) ?? false }
    hooks.beginFileDrag = { owner, path, root, event, frame, image, ended in
        let session = DragSession(owner: owner, leavesApp: true) { _, _ in ended() }
        session.begin(.file(path), from: root, event: event, frame: frame, image: image, size: frame.size)
        return session
    }
    hooks.pointerPlugin = ChatPointerPlugin.init(handler:)
    hooks.makeTooltip = HoverTooltip.init(_:in:text:)
    hooks.attachMenuWindows = { menu, top, side in
        menu.options.topWindow = top as? Window
        menu.options.sideWindow = side as? Window
    }
    hooks.nativeSlot = { LoomNativeSlots.slot($0, ()) }
    hooks.selectManagerIsEmpty = { selectManager.isEmpty }
    hooks.selectManagerRemoveAll = { selectManager.removeAll() }
    hooks.isSelectManagerFirstResponder = { root in
        root.window?.firstResponder === selectManager
    }
    hooks.selectManagerNotificationName = {
        SelectManager.didChangeNotification
    }
    hooks.selectManagerClearAndSelect = { range, layout, stableId, index, root in
        selectManager.removeAll()
        layout.selectedRange.range = range
        selectManager.add(range: range, layout: layout, header: nil, stableId: stableId, index: index)
        if let window = root?.window, window.firstResponder !== selectManager {
            _ = window.makeFirstResponder(selectManager)
        }
    }
    hooks.selectManagerMatchesRange = { stableId, range in
        selectManager.findAll(stableId).contains { $0.0 == range }
    }
    hooks.textSelectionDidDrag = chatTextSelectionDidDrag(from:to:)
    hooks.draggableVisual = ChatLoomDrawnRowActions.draggableVisual
    hooks.fragmentAdMenuItem = ChatLoomDrawnRegionActions.fragmentAdMenuItem
    hooks.scrubAnchor = ChatLoomDrawnRegionActions.scrubAnchor
    hooks.cancelRowActionDates = { owner in
        ChatLoomDrawnRowActionsState.state(for: owner).dates.cancel()
    }
    hooks.performServiceRegion = ChatLoomDrawnService.perform(_:item:local:)
    hooks.activateRegionAnchor = ChatLoomDrawnRegionActions.activateAnchor
    hooks.performRegion = ChatLoomDrawnRegionActions.perform
    hooks.performVisual = { visual, item, owner in
        ChatLoomDrawnRowActions.visual(visual, item: item, owner: owner)
    }
    hooks.showRegionMenu = ChatLoomDrawnRegionActions.showMenu
    hooks.showReactionMenu = { item, frame, local, event, root in
        guard let reaction = ChatLoomDrawnReactions.reaction(in: item, frame: frame, at: local) else { return false }
        return ChatLoomDrawnReactions.showMenu(reaction, event: event, root: root)
    }
    hooks.serviceSelectionTarget = { item in
        guard let service = item as? ChatLoomHistoryServiceItem else { return nil }
        return (service.chatInteraction.presentation.state == .selecting, service.isSelectable, service.message, service.chatInteraction, { service.toggleSelect() })
    }
    hooks.pressRichButton = { item, index in
        (item as? ChatCompactTextItem)?.pressRichButton(index)
    }
    hooks.quoteLookupLayout = { item, messageId in
        if let media = item as? ChatCompactMediaItem { return media.captionQuoteLayout(for: messageId) }
        if let grouped = item as? ChatCompactGroupedAudioItem { return grouped.captionQuoteLayout(for: messageId) }
        guard messageId == nil || item.message?.id == messageId else { return nil }
        if let file = item as? ChatCompactAttachmentItem { return file.captionQuoteLayout }
        if let audio = item as? ChatCompactMediaAudioItem { return audio.captionQuoteLayout }
        guard let text = item as? ChatCompactTextItem else { return nil }
        if let folded = text.foldedBody {
            return .init(value: text.textSpans, blockRanges: folded.blockRanges, blocks: folded.blocks.map { ($0.text, $0.fold) })
        }
        return text.body.map { .init($0) }
    }
    hooks.isServiceCardRow = { item in
        item is ChatCompactServiceCardItem
    }
    hooks.unsupportedWarningAccessibility = { item in
        guard let warning = item as? ChatCompactUnsupportedItem else { return nil }
        return (warning.layout.title, warning.layout.subtitle, warning.layout.action, { [weak warning] in warning?.updateApp() })
    }
    hooks.rowLinkLayout = { item in
        if let service = item as? ChatHistoryServiceRow {
            return service.serviceText
        }
        if let compact = item as? ChatCompactTextItem {
            return compact.body ?? compact.foldedBody?.linkText
        }
        return nil
    }
    hooks.reselectDrawnRows = { host, keys in
        guard let list = host as? ChatLoomHistoryList else { return }
        DispatchQueue.main.async { [weak list] in list?.republishDrawn(keys: keys) }
    }
    hooks.serviceItemSelectedState = { item in
        guard let service = item as? ChatLoomHistoryServiceItem else { return nil }
        return service.message.map { service.chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false
    }
    hooks.setServiceRegions = { owner, key, regions in
        ChatLoomDrawnRowActionsState.state(for: owner).serviceRegions[key] = regions
    }
    hooks.performCardRegion = ChatLoomDrawnCard.perform(_:item:)
    hooks.resourceIsLocal = { owner, id in
        owner.actionsState.resourceIsLocal(id)
    }
    ChatDrawnRowsHooks.shared = hooks
}()

private final class ChatPointerPlugin: PointerPlugin {
    private let handler: ChatPointerHandler

    init(handler: ChatPointerHandler) { self.handler = handler }

    override func didRender(_ view: LoomView) { handler.didRender(view) }
    override func pressed(_ view: LoomView, at point: CGPoint, event: PlatformInputEvent) -> Bool { handler.pressed(view, at: point, event: event) }
    override func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseDragged(view, at: point) }
    override func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseUp(view, at: point) }
    override func windowChanged(_ view: LoomView) { handler.windowChanged(view) }
    override func detach(_ view: LoomView) { handler.detach(view) }
}

func installChatDrawnRowsHooksIfNeeded() {
    _ = installChatDrawnRowsHooksOnce
}

extension ChatCompactWidgetMediaItem: ChatDrawnWidgetMediaRow {
    public var drawnWidgetSourcePrefix: String { Self.sourcePrefix }
    public var drawnWidgetCorners: LoomImageOptions { widgetCorners }
    public var drawnWidgetNetworkNotice: String? { networkNotice }
    public var drawnWidgetNetworkNoticeOrigin: CGPoint { networkNoticeOrigin }
}

extension ChatLoomHistoryTopicItem: ChatDrawnTopicSeparatorRow {
    public var drawnTopicEntry: ChatHistoryEntry { entry }
    public var drawnTopicContext: (any AccountContextProtocol)? { context }
    public var drawnTopicColor: PlatformColor { color }
}

extension ChatLoomDrawnRows {
    var actionsState: ChatLoomDrawnRowActionsState {
        installChatDrawnRowsHooksIfNeeded()
        if let existing = actionsStateStorage as? ChatLoomDrawnRowActionsState {
            return existing
        }
        let created = ChatLoomDrawnRowActionsState()
        actionsStateStorage = created
        return created
    }
}

extension ChatLoomDrawnCardState {
    var list: ChatLoomHistoryList? {
        get { listStorage as? ChatLoomHistoryList }
        set { listStorage = newValue }
    }
}

extension ChatLoomDrawnRowChrome {
    static func addFactCheck(_ layout: FactCheckMessageLayout, frame: CGRect, into chrome: inout Self) -> Bool {
        let main = layout.presentation.activity.main
        let size = ChatHistoryStatus.size
        guard valid(frame), let panel = ChatHistoryStatus.plan("factCheck", [
            "frame": ChatLoomDrawnRecord.rect(frame), "title": size(layout.title.layoutSize), "body": size(layout.text.layoutSize),
            "what": size(layout.whatThisLayout.layoutSize), "lines": .int(layout.text.lineCount), "revealed": .bool(layout.revealed),
            "clarification": .bool(layout.clarification != nil), "bar": ChatLoomReplyBar(colors: layout.presentation.activity).value,
            "ink": ChatLoomDrawnRecord.color(main), "tint": ChatLoomDrawnRecord.color(main.withAlphaComponent(0.2)),
            "fill": ChatLoomDrawnRecord.color(main.withAlphaComponent(0.1)), "border": ChatLoomDrawnRecord.number(.borderSize)
        ]) else { return false }
        func part(_ suffix: String, _ slot: String, _ layout: ChatDrawnSelectableText) -> Bool {
            guard case let .record(point) = panel[slot], let x = point["x"]?.asFiniteDouble, let y = point["y"]?.asFiniteDouble,
                  let used = ChatLoomTextBubble.textFamilies(layout) else { return false }
            let rect = CGRect(origin: CGPoint(x: x, y: y), size: layout.layoutSize)
            guard valid(rect) else { return false }
            chrome.families.formUnion(used)
            chrome.parts.append(.init(suffix: suffix, text: .init(layout, drawingSize: layout.layoutSize, origin: rect.origin)))
            return true
        }
        guard part("fct", "t", layout.title), part("fcw", "q", layout.whatThisLayout), part("fcx", "tx", layout.text) else { return false }
        if let clarification = layout.clarification, !part("fcc", "cl", clarification) { return false }
        chrome.factCheck = panel
        chrome.regions.append((.factCheck, frame))
        return true
    }
}

final class ChatLoomDrawnSelectRow: ChatSelectTextRow {
    let target: ChatLoomDrawnRowTarget
    private weak var root: LoomView?
    private weak var host: ChatLoomDrawnRowHost?

    init(target: ChatLoomDrawnRowTarget, root: LoomView, host: ChatLoomDrawnRowHost?) {
        self.target = target
        self.root = root
        self.host = host
    }

    private func local(windowPoint: NSPoint) -> CGPoint? {
        guard let root else { return nil }
        return target.local(root.convert(windowPoint, from: nil))
    }

    func selectTextBubbleContains(windowPoint: NSPoint) -> Bool? {
        guard let point = local(windowPoint: windowPoint) else { return nil }
        return target.bubble.contains(point)
    }

    var selectTextMessageId: MessageId? { target.item.message?.id }

    func isSelectInGroup(_ location: NSPoint) -> Bool {
        let point = local(windowPoint: location)
        let presentation = target.item.chatInteraction.presentation
        if let files = target.item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            if let message = point.flatMap(files.message(at:)) { return presentation.isSelectedMessageId(message.id) }
            return files.isSelectedMessage
        }
        if let fallback = target.item as? ChatHistoryContentFallbackItem {
            return fallback.isSelectedMessage
        }
        let album = target.item as? ChatCompactMediaItem
        let message = point.flatMap { album?.message(at: $0) } ?? target.item.message
        return message.map { presentation.isSelectedMessageId($0.id) } ?? false
    }

    func toggleSelected(_ select: Bool, in point: NSPoint) {
        if let album = target.item as? ChatCompactMediaItem, album.messages.count > 1 {
            album.select(at: local(windowPoint: point), selected: select)
        } else if let files = target.item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            files.select(at: local(windowPoint: point), selected: select)
        } else if let fallback = target.item as? ChatHistoryContentFallbackItem {
            fallback.select(selected: select)
        } else {
            target.actions.selectMessage(in: target.item, selected: select)
        }
    }

    func canStartTextSelecting() -> Bool {
        target.body != nil
    }

    func selectTextAllowsDoubleAction(windowPoint: NSPoint) -> Bool {
        guard let point = local(windowPoint: windowPoint) else { return false }
        return target.allowsDoubleAction(at: point, host: host)
    }

    func selectTextRestoreFocus(in window: Window) {
        if !selectManager.isEmpty {
            _ = window.makeFirstResponder(selectManager)
        }
    }

    func canDropSelection() -> Bool {
        true
    }
}

extension ChatLoomDrawnTextSelection {
    func select(range: NSRange, start: NSPoint, end: NSPoint, manager: SelectManager, header: ChatSelectionCopyHeader?, stableId: AnyHashable, index: Int) {
        layout.selectedRange.range = range
        layout.selectedRange.anchor = start.x > end.x ? range.max : range.min
        manager.add(range: range, layout: layout, copyHeader: header, stableId: stableId, index: index)
        changed()
    }
}

extension ChatLoomHistoryListHost: ChatSelectTextDrawnSource {
    func selectionMessageIds(at row: Int) -> [MessageId] {
        (model.optionalItem(at: row) as? ChatHistoryMessageRow)?.messages.map(\.id) ?? []
    }

    func selectionChatRow(at row: Int) -> ChatSelectTextRow? {
        guard let item = model.optionalItem(at: row), list.interaction?.native != nil, let root = list.loomView,
              let target = list.drawnTarget(for: item) else { return nil }
        return ChatLoomDrawnSelectRow(target: target, root: root, host: list)
    }

    func selectionDrawnText(at row: Int) -> (sources: ChatTextSelectionSources, header: ChatSelectionCopyHeader?)? {
        guard let item = model.optionalItem(at: row) else { return nil }
        return list.selectionDrawnText(for: item)
    }

    func selectionHandle(_ event: PlatformInputEvent) -> Bool {
        list.handleNative(event)
    }
}

extension ChatLoomHistoryList {
    func selectionDrawnText(for item: HostedRowItem) -> (sources: ChatTextSelectionSources, header: ChatSelectionCopyHeader?)? {
        guard let native = interaction?.native, rowView(for: item) == nil, let target = drawnTarget(for: item) else { return nil }
        let texts = native.textSelections(for: target)
        guard !texts.isEmpty else { return nil }
        let header = target.item.message.map {
            ChatSelectionCopyHeader($0, timeDifference: target.item.context.timeDifference, threadId: target.item.chatInteraction.chatLocation.threadId)
        }
        return (.mixed(texts.map { .drawn($0) }), header)
    }
}

extension LoomView {
    func showRowMenu(_ items: [ContextMenuItem], event: PlatformInputEvent, appearance: ColorPalette?,
                     top: PlatformWindow?, side: PlatformWindow?, onClose: (() -> Void)? = nil) {
        showMenu(items, event: event, appearance: appearance, topWindow: top as? Window, sideWindow: side as? Window, onClose: onClose)
    }
}
