import PlatformServices
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import FoundationUtils

final class ChatLoomDrawnDateHover: LoomRuntimeDelegate {
    private final class CounterLanguage: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }

        func formatted(_ key: String, _ arguments: [Value]) -> String? {
            guard key == "Stats.GroupTopPosterMessages_other", let count = arguments.first?.asInt else { return nil }
            return L.stats.groupTopPosterMessages(count)
        }
    }

    private static let document = try? LoomScreenSource.bundled(id: "chat.history.date-hover", bundle: .module).bundledDocument()

    static func makePolicy() -> LoomRuntime? {
        document.map { LoomRuntime(document: $0, environment: CounterLanguage(), trust: .app) }
    }

    private var policy: LoomRuntime?
    private weak var list: ChatLoomHistoryList?
    private weak var hoveredItem: ChatLoomHistoryDateItem?
    var hovered: Int? { policy?.value(of: "hovered")?.asInt }
    private var expanded: Int? { policy?.value(of: "expanded")?.asInt }
    private let request = MetaDisposable()
    private var requestGeneration = 0

    private struct PreparedCount {
        weak var item: ChatLoomHistoryDateItem?
        let key: Int
        let width: CGFloat
        var layout: LoomHostTextLayout?
    }
    private var prepared: PreparedCount?

    deinit {
        request.dispose()
    }

    func hover(_ key: Int?, list: ChatLoomHistoryList) {
        let item = key.flatMap { list.item(for: $0) as? ChatLoomHistoryDateItem }
        guard key != hovered || list !== self.list || item !== hoveredItem else { return }
        if policy == nil, key != nil, let runtime = Self.makePolicy() {
            runtime.delegate = self
            policy = runtime
        }
        self.list = list
        hoveredItem = item
        _ = policy?.handle("hover", [key.map(Value.int) ?? .null, Self.cacheSource(for: item?.messageCountLocation), .double(CFAbsoluteTimeGetCurrent())])
    }

    func cancel() {
        _ = policy?.handle("cancel")
    }

    private func invalidateRequest() {
        requestGeneration += 1
        request.set(nil)
        prepared = nil
    }

    static func cacheSource(for location: SearchMessagesLocation?) -> Value {
        guard case let .peer(peer, nil, nil, nil, thread, start, end)? = location else { return .null }
        return .list([
            .string(String(peer.toInt64())), thread.map { .string(String($0)) } ?? .null,
            start.map { .int(Int($0)) } ?? .null, end.map { .int(Int($0)) } ?? .null
        ])
    }

    private func probe(_ key: Int, runtime: LoomRuntime) {
        guard hovered == key, let item = hoveredItem, list?.item(for: key) === item, let interaction = item.chatInteraction,
              let location = item.messageCountLocation else { return }
        let source = Self.cacheSource(for: location)
        _ = runtime.handle("probeChecked", [.int(key), source, .double(CFAbsoluteTimeGetCurrent())])
        guard runtime.value(of: "fetch")?.isTruthy == true else { return }
        let generation = requestGeneration
        request.set((chatDateMessageCount(context: interaction.interactionContext, location: location) |> deliverOnMainQueue).start(next: { [weak self, weak item] count in
            guard let self, let item, self.requestGeneration == generation, self.hovered == key,
                  self.list?.item(for: key) === item, item.messageCountLocation == location else { return }
            _ = self.policy?.handle("reply", [.int(key), source, count.map(Value.int) ?? .null, .double(CFAbsoluteTimeGetCurrent())])
        }))
    }

    func preparedCount(for key: Int, item: ChatLoomHistoryDateItem, width: CGFloat) -> LoomHostTextLayout? {
        guard expanded == key, hoveredItem === item, let policy, let location = item.messageCountLocation,
              case let .record(displayed)? = policy.value(of: "displayed"), displayed["source"] == Self.cacheSource(for: location) else { return nil }
        if let prepared, prepared.key == key, prepared.item === item, prepared.width == width {
            return prepared.layout
        }
        let metrics = LoomRecord(ChatLoomDrawnService.dateMetrics)
        let titleWidth = item.text.service?.size.width ?? 0
        guard policy.handle("prepareCounter", [.double(Double(width)), .double(Double(titleWidth)),
                                                .bool(item.monoforumState == .vertical), .record(metrics)]),
              case let .record(plan)? = policy.value(of: "counterPlan"), let label = plan["label"]?.asString,
              let textWidth = plan["width"]?.asFiniteDouble else { return nil }
        prepared = PreparedCount(item: item, key: key, width: width, layout: nil)
        let generation = requestGeneration
        item.prepareCountText(label, glass: false, width: textWidth) { [weak self, weak item] layout in
            guard let self, let item, self.requestGeneration == generation, self.expanded == key,
                  self.list?.item(for: key) === item, item.messageCountLocation == location,
                  self.prepared?.item === item, self.prepared?.width == width else { return }
            self.prepared?.layout = layout
            if layout != nil { self.list?.republishDrawn(keys: [key]) }
        }
        return nil
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        switch name {
        case "invalidate":
            invalidateRequest()
        case "probe":
            if let key = args.first?.asInt { probe(key, runtime: runtime) }
        case "redraw":
            if let key = args.first?.asInt { list?.republishDrawn(keys: [key]) }
        default:
            break
        }
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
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
            return factCheck(layout, frame: frame, local: local, root: root, rootRect: target.rootRect)
        }
        return false
    }

    static func factCheck(_ layout: FactCheckMessageLayout, frame: CGRect, local: CGPoint, root: LoomView, rootRect: (CGRect) -> CGRect) -> Bool {
        let point = CGPoint(x: local.x - frame.minX, y: local.y - frame.minY)
        let title = layout.title.layoutSize
        let what = layout.whatThisLayout.layoutSize
        let whatBox = CGRect(x: 10 + title.width + 6, y: 4, width: what.width + 6, height: what.height + 2)
        if whatBox.contains(point) {
            LoomTooltip.show(at: .init(view: root, rect: rootRect(whatBox.offsetBy(dx: frame.minX, dy: frame.minY))), text: L.factCheck.infoSecond(layout.country), alignment: .leading)
            return true
        }
        guard layout.text.lineCount > 2 else { return false }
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
}

extension ChatLoomHistoryList {
    var drawnOwner: ChatLoomDrawnRows? { drawnRows }

    func drawnServiceHit(atRoot point: CGPoint) -> (key: Int, item: HostedRowItem, region: ChatLoomDrawnService.Region)? {
        guard let owner = drawnRows, let hit = realizedRow(at: point), owner.registration(for: hit.key)?.families.contains(.service) == true,
              let item = self.item(for: hit.key) else { return nil }
        let local = drawnSpace(key: hit.key, rect: hit.rect).local(point)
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

    func drawnVisualRegion(key: Int, local: CGPoint) -> ChatLoomVisualBubble.Region? {
        guard let owner = drawnRows, owner.registration(for: key)?.families.contains(.visual) == true else { return nil }
        let hits = (owner.visual.regions[key] ?? []).filter { $0.frame.contains(local) }
        return hits.last(where: { $0.kind != .media }) ?? hits.last
    }

    func drawnDateHover(_ event: PlatformInputEvent, exposed: Bool? = nil) {
        guard let owner = drawnRows, let root = loomView else { return }
        var key: Int?
        if let window = root.window, event.hostWindow === window, window.isKeyWindow,
           (exposed ?? (window.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: root) == true)),
           let hit = drawnServiceHit(atRoot: root.convert(event.locationInWindow, from: nil)), hit.region == .datePill {
            key = hit.key
        }
        let dates = ChatLoomDrawnRowActionsState.state(for: owner).dates
        guard key != nil || dates.hovered != nil else { return }
        dates.hover(key, list: self)
    }

    func drawnInteractionRegion(for item: HostedRowItem, innerId: AnyHashable) -> InteractionContentAnchor.Region? {
        guard let root = loomView, let target = drawnTarget(for: item), let owner = drawnRows else { return nil }
        let visible = target.row.intersection(root.bounds)
        guard !visible.isNull, !visible.isEmpty else { return nil }
        let media = (owner.visual.regions[target.key] ?? []).filter { $0.kind == .media }
        var frame: CGRect?
        if let id = innerId.base as? ChatHistoryEntryId {
            switch id {
            case let .message(message):
                frame = media.first(where: { $0.message == message.id })?.morphFrame
            case let .mediaId(index, _):
                if let index = index.base as? Int {
                    frame = media.first(where: { $0.index == index })?.morphFrame
                }
            default:
                break
            }
        }
        if frame == nil { frame = media.first?.morphFrame }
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
        guard let frame, frame.width >= 1, frame.height >= 1 else { return nil }
        return InteractionContentAnchor.Region(view: root, rect: target.rootRect(frame))
    }
}
