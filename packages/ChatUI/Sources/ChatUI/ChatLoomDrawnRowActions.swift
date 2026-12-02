import Cocoa
import ChatModeTypes
import InAppSettings
import LoomUI
import Localization
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

final class ChatLoomDrawnMorphProxy: NSView {
    private let image: CGImage?

    init(frame: NSRect, image: CGImage?) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func copy() -> Any {
        let view = NSView(frame: bounds)
        view.wantsLayer = true
        view.layer?.contents = image
        return view
    }
}

final class ChatLoomDrawnDateHover {
    private struct Cached {
        let location: SearchMessagesLocation
        let count: Int
        let time: CFAbsoluteTime
    }

    static let longOverDelay: Double = 0.3
    static let cacheLifetime: CFAbsoluteTime = 30

    private weak var list: ChatLoomHistoryList?
    private(set) var hovered: Int?
    private(set) var expanded: Int?
    private var cache: [Int: Cached] = [:]
    private let longOver = MetaDisposable()
    private let request = MetaDisposable()
    private var requestId = 0
    private struct PreparedCount {
        weak var item: ChatLoomHistoryDateItem?
        let key: Int
        let width: CGFloat
        var layout: LoomHostTextLayout?
    }
    private var prepared: PreparedCount?

    deinit {
        longOver.dispose()
        request.dispose()
    }

    func hover(_ key: Int?, list: ChatLoomHistoryList) {
        self.list = list
        guard key != hovered else { return }
        cancel()
        hovered = key
        guard let key else { return }
        if fresh(key) != nil { expand(key) }
        longOver.set((Signal<Void, NoError>.single(()) |> delay(Self.longOverDelay, queue: .mainQueue())).start(next: { [weak self] in
            self?.requestCount(key)
        }))
    }

    func cancel() {
        requestId += 1
        longOver.set(nil)
        request.set(nil)
        prepared = nil
        guard let previous = expanded else { return }
        expanded = nil
        list?.republishDrawn(keys: [previous])
    }

    private func location(_ key: Int) -> SearchMessagesLocation? {
        (list?.item(for: key) as? ChatHistoryDateSeparator)?.messageCountLocation
    }

    private func fresh(_ key: Int) -> Int? {
        guard let entry = cache[key], let location = location(key), entry.location == location,
              CFAbsoluteTimeGetCurrent() - entry.time < Self.cacheLifetime else { return nil }
        return entry.count
    }

    private func requestCount(_ key: Int) {
        guard hovered == key, let item = list?.item(for: key) as? ChatHistoryDateSeparator, let interaction = item.chatInteraction,
              let location = item.messageCountLocation else { return }
        if fresh(key) != nil {
            expand(key)
            return
        }
        requestId += 1
        let id = requestId
        request.set((chatDateMessageCount(context: interaction.interactionContext, location: location) |> deliverOnMainQueue).start(next: { [weak self] count in
            guard let self, self.requestId == id, self.hovered == key, let count, count > 0, self.location(key) == location else { return }
            let now = CFAbsoluteTimeGetCurrent()
            self.cache = self.cache.filter { now - $0.value.time < Self.cacheLifetime }
            self.cache[key] = Cached(location: location, count: count, time: now)
            self.expand(key)
        }))
    }

    func preparedCount(for key: Int, item: ChatLoomHistoryDateItem, width: CGFloat) -> LoomHostTextLayout? {
        guard expanded == key, let count = cache[key]?.count else { return nil }
        if let prepared, prepared.key == key, prepared.item === item, prepared.width == width {
            return prepared.layout
        }
        prepared = PreparedCount(item: item, key: key, width: width, layout: nil)
        item.countText(count, glass: false, width: width) { [weak self, weak item] layout in
            guard let self, let item, self.expanded == key, self.prepared?.item === item, self.prepared?.width == width else { return }
            self.prepared?.layout = layout
            if layout != nil { self.list?.republishDrawn(keys: [key]) }
        }
        return nil
    }

    private func expand(_ key: Int) {
        guard expanded != key else { return }
        let previous = expanded
        expanded = key
        list?.republishDrawn(keys: Set([previous, key].compactMap { $0 }))
    }
}

final class ChatLoomDrawnRowActionsState {
    static func state(for owner: ChatLoomDrawnRows) -> ChatLoomDrawnRowActionsState {
        owner.actionsState
    }

    var serviceRegions: [Int: [(region: ChatLoomDrawnService.Region, frame: CGRect)]] = [:]
    let dates = ChatLoomDrawnDateHover()

    private final class Fetch {
        let disposable = DisposableSet()
        let count: Int
        var remaining: Int

        init(count: Int) {
            self.count = count
            self.remaining = count
        }
    }

    private var fetches: [String: Fetch] = [:]

    var fetchCount: Int { fetches.count }

    func fetch(_ id: String, _ signals: [Signal<Void, NoError>]) {
        cancelFetch(id)
        guard !signals.isEmpty else { return }
        let fetch = Fetch(count: signals.count)
        fetches[id] = fetch
        for signal in signals {
            let finished: () -> Void = { [weak self, weak fetch] in
                DispatchQueue.main.async {
                    self?.finished(id, fetch)
                }
            }
            fetch.disposable.add(signal.start(completed: finished))
        }
    }

    private func finished(_ id: String, _ fetch: Fetch?) {
        guard let fetch else { return }
        fetch.remaining -= 1
        if fetch.remaining == 0, fetches[id] === fetch {
            fetches[id] = nil
        }
    }

    func cancelFetch(_ id: String) {
        fetches.removeValue(forKey: id)?.disposable.dispose()
    }

    func resourceIsLocal(_ id: String) {
        guard fetches[id]?.count == 1 else { return }
        cancelFetch(id)
    }

    deinit {
        for fetch in fetches.values {
            fetch.disposable.dispose()
        }
    }
}

enum ChatLoomDrawnRowActions {
    static let proxyLifetime: Double = 5

    static func morphProxy(root: LoomView, rect: CGRect) -> NSView? {
        guard root.window != nil, rect.width >= 1, rect.height >= 1 else { return nil }
        let proxy = ChatLoomDrawnMorphProxy(frame: rect, image: ModalMorphTransition.controlImage(root, rect: rect))
        root.addSubview(proxy)
        DispatchQueue.main.asyncAfter(deadline: .now() + proxyLifetime) { [weak proxy] in
            proxy?.removeFromSuperview()
        }
        return proxy
    }

    static func chrome(_ region: ChatLoomTextBubble.Region, target: ChatLoomDrawnRowTarget, local: CGPoint, root: LoomView) -> Bool {
        if region == .avatar, let row = target.item as? ChatFloatingAvatarRow, row.peer != nil,
           target.regions.contains(where: { $0.region == .avatar && $0.frame.contains(local) }) {
            row.openInfo()
            return true
        }
        if region == .share, target.item.isSharable, let message = target.item.message {
            ChatHistoryRowActions.share(message, interaction: target.item.chatInteraction)
            return true
        }
        if region == .factCheck, let text = target.item as? ChatCompactTextItem, let layout = text.factCheckLayout,
           let frame = target.regions.filter({ $0.region == region }).map(\.frame).last(where: { $0.contains(local) }) {
            return factCheck(layout, frame: frame, local: local, root: root, rootRect: { $0.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY) })
        }
        return false
    }

    static func factCheck(_ layout: FactCheckMessageLayout, frame: CGRect, local: CGPoint, root: LoomView, rootRect: (CGRect) -> CGRect) -> Bool {
        let point = CGPoint(x: local.x - frame.minX, y: local.y - frame.minY)
        let title = layout.title.layoutSize
        let what = layout.whatThisLayout.layoutSize
        let whatBox = CGRect(x: 10 + title.width + 6, y: 4, width: what.width + 6, height: what.height + 2)
        if whatBox.contains(point) {
            tooltip(for: root, text: L.factCheck.infoSecond(layout.country), alignment: .left,
                    rect: rootRect(whatBox.offsetBy(dx: frame.minX, dy: frame.minY)))
            return true
        }
        guard layout.text.lines.count > 2 else { return false }
        let control = CGRect(x: frame.width - 15 - 10, y: frame.height - 15 - 2, width: 15, height: 15)
        if control.contains(point) {
            layout.chatInteraction.revealFactCheck(layout.message.id)
            return true
        }
        let textTop = 2 + title.height
        let text = CGRect(x: 10, y: textTop, width: layout.text.layoutSize.width, height: max(0, min(layout.text.layoutSize.height, frame.height - textTop)))
        guard !layout.revealed, text.contains(point) else { return false }
        layout.chatInteraction.revealFactCheck(layout.message.id)
        return true
    }

    struct VisualCell {
        let parent: Message
        var media: Media?
        var parameters: ChatMediaLayoutParameters?
        var preview: TelegramMediaImage?
        var map: ChatMediaMapLayoutParameters?
    }

    static func cell(_ region: ChatLoomVisualBubble.Region, item: ChatHistoryMessageRow) -> VisualCell? {
        guard let message = item.message else { return nil }
        if let compact = item as? ChatCompactMediaItem, compact.paid != nil {
            let items = compact.paidItems
            guard items.indices.contains(region.index) else { return nil }
            switch items[region.index] {
            case let .full(full):
                let parameters = compact.paidParameters
                return VisualCell(parent: message, media: full.media, parameters: parameters.indices.contains(region.index) ? parameters[region.index] : nil)
            case let .preview(preview):
                return VisualCell(parent: message, media: nil, parameters: nil, preview: preview.image)
            }
        }
        if let compact = item as? ChatCompactMediaItem, compact.messages.indices.contains(region.index) {
            let cell = compact.visualCell(region.index)
            return VisualCell(parent: cell.message, media: cell.media, parameters: cell.parameters)
        }
        if let map = item as? ChatCompactLocationItem {
            return VisualCell(parent: message, map: map.parameters)
        }
        return nil
    }

    private static func watchID(_ cell: VisualCell) -> String? {
        let key: String
        if let image = cell.media as? TelegramMediaImage {
            key = "\(image.imageId.namespace)_\(image.imageId.id)"
        } else if let file = cell.media as? TelegramMediaFile {
            key = "\(file.fileId.namespace)_\(file.fileId.id)"
        } else {
            return nil
        }
        return "\(ChatLoomVisualBubble.identity(cell.parent.id))/\(key)"
    }

    static func draggableVisual(_ region: ChatLoomVisualBubble.Region, item: ChatHistoryMessageRow, owner: ChatLoomDrawnRows) -> (Media, Message)? {
        guard region.kind == .media, let cell = cell(region, item: item), let media = cell.media,
              let parameters = cell.parameters, !parameters.isProtected,
              let id = watchID(cell), case .Local? = owner.visual.status(id)?.authentic else { return nil }
        let sensitive = cell.parent.isSensitiveContent(platform: "ios", contentSettings: item.context.contentSettings) && !item.context.contentConfig.sensitiveContentEnabled
        if cell.parent.isMediaSpoilered || parameters.forceSpoiler || sensitive {
            guard parameters.isRevealed else { return nil }
        }
        return (media, cell.parent)
    }

    static func visualPreview(_ region: ChatLoomVisualBubble.Region, item: ChatHistoryMessageRow, owner: ChatLoomDrawnRows) -> (Media, Message)? {
        guard let cell = cell(region, item: item), let media = cell.media, let id = watchID(cell),
              case .Local? = owner.visual.status(id)?.display else { return nil }
        let parent = cell.parent
        let context = item.context
        let sensitive = parent.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
        if parent.isMediaSpoilered || cell.parameters?.forceSpoiler == true || sensitive {
            guard cell.parameters?.isRevealed == true else { return nil }
        }
        return (media, parent)
    }

    @discardableResult
    static func visual(_ region: ChatLoomVisualBubble.Region, item: ChatHistoryMessageRow, owner: ChatLoomDrawnRows) -> Bool {
        guard let cell = cell(region, item: item) else { return false }
        if let map = cell.map {
            guard region.kind == .media else { return false }
            map.execute()
            return true
        }
        if let compact = item as? ChatCompactMediaItem, compact.paid != nil {
            switch region.kind {
            case .unlock:
                guard let image = compact.paidPreviewImage else { return false }
                compact.buyPaid(image: image)
                return true
            case .media:
                if let preview = cell.preview {
                    compact.buyPaid(image: preview)
                    return true
                }
            default:
                break
            }
        }
        switch region.kind {
        case .media, .progress:
            return execute(cell, isControl: region.kind == .progress, usesAuthenticInteractionStatus: region.usesAuthenticInteractionStatus,
                           item: item, owner: owner)
        case .download:
            fetch(cell, context: item.context, owner: owner)
            return true
        case .cancel:
            cancelFetching(cell, owner: owner)
            return true
        default:
            return false
        }
    }

    private static func execute(_ cell: VisualCell, isControl: Bool, usesAuthenticInteractionStatus: Bool, item: ChatHistoryMessageRow, owner: ChatLoomDrawnRows) -> Bool {
        guard let parameters = cell.parameters, let id = watchID(cell) else { return false }
        let parent = cell.parent
        let context = item.context
        if !isControl {
            let sensitive = parent.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
            if (parent.isMediaSpoilered || parameters.forceSpoiler || sensitive) && !parameters.isRevealed, parameters.canReveal {
                parameters.revealMedia(parent)
                return true
            }
        }
        guard let status = owner.visual.status(id) else { return false }
        switch usesAuthenticInteractionStatus ? status.authentic : status.display {
        case .Fetching, .Paused:
            guard isControl else { return false }
            if parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed) {
                let engine = context.engine.messages
                _ = context.account.postbox.transaction({ transaction -> Void in
                    engine.deleteMessages(transaction: transaction, ids: [parent.id])
                }).start()
            }
            cancelFetching(cell, owner: owner)
        case .Remote:
            fetch(cell, context: context, owner: owner)
        case .Local:
            open(cell)
        }
        return true
    }

    private static func open(_ cell: VisualCell) {
        guard let parameters = cell.parameters else { return }
        let parent = cell.parent
        if (parent.isMediaSpoilered || parameters.forceSpoiler) && !parameters.isRevealed {
            parameters.revealMedia(parent)
        } else {
            if let media = cell.media, let kind = EngineFeedMediaKind(media: media) {
                parameters.feedInteraction?.reportFeedEvent?(parent.id, .openMedia(kind))
            }
            parameters.showMedia(parent)
        }
    }

    private static func fetch(_ cell: VisualCell, context: any AccountContextProtocol, owner: ChatLoomDrawnRows) {
        guard let id = watchID(cell) else { return }
        let parent = cell.parent
        var signals: [Signal<Void, NoError>] = []
        if let file = cell.media as? TelegramMediaFile, !file.isLocalResource {
            signals.append(messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent), file: file, userInitiated: true))
        } else if let image = cell.media as? TelegramMediaImage, !image.isLocalResource {
            signals.append(chatMessagePhotoInteractiveFetched(account: context.account, imageReference: ImageMediaReference.message(message: MessageReference(parent), media: image)))
            if let video = image.video, !parent.containsSecretMedia {
                signals.append(messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent), file: video, userInitiated: true))
            }
        } else {
            return
        }
        ChatLoomDrawnRowActionsState.state(for: owner).fetch(id, signals)
    }

    private static func cancelFetching(_ cell: VisualCell, owner: ChatLoomDrawnRows) {
        guard let media = cell.media, let parameters = cell.parameters else { return }
        if let id = watchID(cell) {
            ChatLoomDrawnRowActionsState.state(for: owner).cancelFetch(id)
        }
        parameters.cancelOperation(cell.parent, media)
    }

    static func openDate(_ item: any ChatHistoryDateSeparator) {
        guard let interaction = item.chatInteraction else { return }
        let canOpenCalendar: Bool
        switch interaction.mode {
        case .history, .thread:
            canOpenCalendar = true
        default:
            canOpenCalendar = false
        }
        if canOpenCalendar, !interaction.isLogInteraction, !interaction.isGlobalSearchMessage {
            let chatLocation = interaction.chatLocation
            if let controller = ChatNavigationHooks.shared.makeCalendarModal(interaction.interactionContext, interaction.peerId, chatLocation.threadId, Date(timeIntervalSince1970: TimeInterval(item.timestamp)), { [weak interaction] date in
                guard let interaction, interaction.chatLocation == chatLocation else { return }
                interaction.jumpToDate(date)
            }) {
                showModal(with: controller, for: interaction.interactionContext.window)
                return
            }
        }
        if let location = item.messageCountLocation, case let .peer(_, _, _, _, _, minDate?, _) = location {
            interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(minDate)))
        } else {
            let timeDifference = interaction.mode == .scheduled ? 0 : interaction.interactionContext.timeDifference
            interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(item.timestamp) + timeDifference))
        }
    }
}

extension ChatLoomHistoryList {
    var drawnOwner: ChatLoomDrawnRows? { drawnRows }

    func drawnServiceHit(atRoot point: CGPoint) -> (key: Int, item: HostedRowItem, region: ChatLoomDrawnService.Region)? {
        guard let owner = drawnRows, let hit = realizedRow(at: point), owner.registration(for: hit.key)?.families.contains(.service) == true,
              let item = self.item(for: hit.key) else { return nil }
        let local = CGPoint(x: point.x - hit.rect.minX - drawnOffset(hit.key), y: point.y - hit.rect.minY)
        if let warning = item as? ChatCompactUnsupportedItem {
            return warning.layout.pillRect(in: warning.cardFrame).contains(local) ? (hit.key, item, .updateApp) : nil
        }
        let regions = ChatLoomDrawnRowActionsState.state(for: owner).serviceRegions[hit.key]
        guard let region = regions?.first(where: { $0.frame.contains(local) })?.region else { return nil }
        return (hit.key, item, region)
    }

    func drawnServiceRow(atRoot point: CGPoint) -> (key: Int, item: HostedRowItem, local: CGPoint)? {
        guard let owner = drawnRows, let hit = realizedRow(at: point), owner.registration(for: hit.key)?.families.contains(.service) == true,
              let item = self.item(for: hit.key) else { return nil }
        return (hit.key, item, CGPoint(x: point.x - hit.rect.minX, y: point.y - hit.rect.minY))
    }

    func drawnServiceMorphSource(key: Int, region: ChatLoomDrawnService.Region) -> NSView? {
        guard let root = loomView, let owner = drawnRows, let row = drawnRowRect(key: key),
              let frame = ChatLoomDrawnRowActionsState.state(for: owner).serviceRegions[key]?.first(where: { $0.region == region })?.frame else { return nil }
        return ChatLoomDrawnRowActions.morphProxy(root: root, rect: frame.offsetBy(dx: row.minX + drawnOffset(key), dy: row.minY))
    }

    func drawnVisualRegion(key: Int, local: CGPoint) -> ChatLoomVisualBubble.Region? {
        guard let owner = drawnRows, owner.registration(for: key)?.families.contains(.visual) == true else { return nil }
        let hits = (owner.visual.regions[key] ?? []).filter { $0.frame.contains(local) }
        return hits.last(where: { $0.kind != .media }) ?? hits.last
    }

    func drawnDateHover(_ event: NSEvent) {
        guard let owner = drawnRows, let root = loomView else { return }
        var key: Int?
        if let window = root.window, event.window === window, window.isKeyWindow,
           window.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: root) == true,
           let hit = drawnServiceHit(atRoot: root.convert(event.locationInWindow, from: nil)), hit.region == .datePill {
            key = hit.key
        }
        let dates = ChatLoomDrawnRowActionsState.state(for: owner).dates
        guard key != nil || dates.hovered != nil else { return }
        dates.hover(key, list: self)
    }

    func drawnInteractionView(for item: HostedRowItem, innerId: AnyHashable) -> NSView? {
        guard let root = loomView, let target = drawnTarget(for: item), let owner = drawnRows else { return nil }
        let visible = target.row.intersection(root.bounds)
        guard !visible.isNull, !visible.isEmpty else { return nil }
        let media = (owner.visual.regions[target.key] ?? []).filter { $0.kind == .media }
        var frame: CGRect?
        if let id = innerId.base as? ChatHistoryEntryId {
            switch id {
            case let .message(message):
                frame = media.first(where: { $0.message == message.id })?.frame
            case let .mediaId(index, _):
                if let index = index.base as? Int {
                    frame = media.first(where: { $0.index == index })?.frame
                }
            default:
                break
            }
        }
        if frame == nil { frame = media.first?.frame }
        if frame == nil, let sticker = target.item as? ChatCompactStickerItem, sticker.staticSticker != nil {
            frame = sticker.geometry.content
        }
        if frame == nil, target.item is ChatHistoryServiceRow {
            frame = ChatLoomDrawnRowActionsState.state(for: owner).serviceRegions[target.key]?.first(where: { $0.region == .photo })?.frame
                ?? target.anchors.first(where: { $0.id == ChatLoomDrawnCard.anchorPrefix + "photo" })?.frame
        }
        if frame == nil {
            let anchors = target.anchors.filter { $0.id == "webpage:media" || $0.id.hasPrefix("webpage:media:") || $0.id == "poll:media"
                || $0.id == "poll:explanation:media" || $0.id.hasPrefix("richtext:media:") }
            if let id = innerId.base as? ChatHistoryEntryId, case let .mediaId(index, _) = id, let index = index.base as? Int {
                frame = anchors.first(where: { $0.id == "webpage:media:\(index)" || $0.id == "richtext:media:\(index)" })?.frame
            }
            if frame == nil { frame = anchors.first?.frame }
        }
        if frame == nil, let thumbs = ChatLoomDrawnAudioLive.live(for: owner)?.thumbs(for: target.key), !thumbs.isEmpty {
            if let id = innerId.base as? ChatHistoryEntryId, case let .message(message) = id {
                frame = thumbs.first(where: { $0.message == message.id })?.frame
            }
            if frame == nil, thumbs.count == 1 { frame = thumbs.first?.frame }
        }
        guard let frame else { return nil }
        return ChatLoomDrawnRowActions.morphProxy(root: root, rect: frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY))
    }
}
