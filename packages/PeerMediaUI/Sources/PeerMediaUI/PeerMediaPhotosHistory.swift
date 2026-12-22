import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import LoomAppKit; import FoundationUtils; import TelegramTheme
import ChatHistoryModel
import ChatModeTypes
import TelegramMedia
import InputDataUI
import TelegramContext
import TelegramMediaImages
import TelegramUtils
import LoomCore
import LoomTelegram
import LoomUI

public final class PeerMediaPhotosPage: PeerMediaSearchBase {
    public internal(set) var onTheTop = true
}

public func PeerMediaPhotosController(context: any AccountContextProtocol, chatInteraction: AnyObject, threadInfo: ThreadInfo?, peerId: PeerId, tags: MessageTags, isEmbeddedInProfile: Bool = false, page: PeerMediaPhotosPage, profileTheme: Signal<PeerMediaProfileColors?, NoError> = .single(nil)) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let interaction: any PeerMediaChatInteraction
    if let adapted = chatInteraction as? any PeerMediaChatInteraction {
        interaction = adapted
    } else if PeerMediaUIHooks.isInstalled {
        interaction = PeerMediaUIHooks.shared.adaptChatInteraction(chatInteraction, context, peerId)
    } else {
        interaction = PlaceholderPeerMediaChatInteraction(context: context, peerId: peerId)
    }
    let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let history = PeerMediaPhotosHistory(context: context, chatInteraction: interaction, threadInfo: threadInfo, peerId: peerId, tags: tags, isEmbeddedInProfile: isEmbeddedInProfile, page: page, profileTheme: profileTheme, images: images)
    let state = Signal<Value, NoError> { [weak history] subscriber in
        guard let history else { return EmptyDisposable }
        return ActionDisposable(action: history.subscribe(update: subscriber.putNext))
    }
    let input = PeerMediaInput(state: state, page: { [weak history] provider in
        if provider == "search" { history?.searchMore() }
        else if let direction = PeerMediaHistoryDirection(rawValue: provider) { history?.page(direction) }
    }, fetch: nil, cancel: nil, save: { [weak history] key, quality, reply in
        guard let message = history?.message(key) else { return reply("") }
        PeerMediaPhotoExports.save(message, quality: quality, context: context, reply: reply)
    })
    guard let source = PeerMediaUIHooks.shared.sharedMedia?(context, input) else { return nil }
    let layers: LoomHostedLayerFactory = { element in
        let prefix = "peermedia:"
        guard element.style.image.hasPrefix(prefix) else { return nil }
        let key = String(element.style.image.dropFirst(prefix.count))
        guard let message = history.message(key), let file = message.media.first as? TelegramMediaFile else { return nil }
        return GifPreviewPlaybackLayer(account: context.account, reference: .message(message: MessageReference(message), media: file), playbackVisibleAncestorID: key)
    }
    let analytics = tags.contains(.gif) ? "peer_info.media.gifs" : "peer_info.media.photos"
    guard let screen = LoomScreens.make(.bundled(id: "peermedia.photos", bundle: .module), environment: environment, account: context,
        title: " ", state: ["session": .string(source.key)], layers: layers, images: images, meta: ["analytics": .string(analytics)],
        onClose: source.close) as? LoomScreenController else {
        source.close()
        return nil
    }
    screen.isEmbeddedPage = true
    screen.scrollElasticity = .none
    history.screen = screen
    screen.onPublish = history.publishAction
    return screen
}

private enum PeerMediaPhotoExports {
    static func qualities(_ message: Message, file: TelegramMediaFile, context: any AccountContextProtocol) -> Value {
        guard isHLSVideo(file: file), let quality = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else { return .null }
        struct Variant: Encodable { let height: Int; let bytes: Int64? }
        struct Options: Encodable { let premium: Bool; let originalBytes: Int64?; let variants: [Variant] }
        let variants = quality.qualityFiles.map { Variant(height: $0.key, bytes: $0.value.media.size) }
        return (try? LoomValueEncoder.encode(Options(premium: context.isPremium, originalBytes: file.size, variants: variants))) ?? .null
    }

    static func save(_ message: Message, quality: Int?, context: any AccountContextProtocol, reply: @escaping (String) -> Void) {
        guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
            if let image = message.media.first(where: { $0 is TelegramMediaImage }) as? TelegramMediaImage {
                saveImageAs(image, context: context, message: message)
            }
            reply("")
            return
        }
        guard quality != nil, isHLSVideo(file: file), HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) != nil else {
            saveAs(file, context: context, message: message)
            reply("")
            return
        }
        guard let target = qualityFile(message, quality: quality) else {
            reply("")
            return
        }
        let status = chatMessageFileStatus(context: context, message: message, file: target) |> take(1) |> deliverOnMainQueue
        _ = status.startStandalone(next: { status in
            if status != .Local {
                _ = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: MessageReference(message), file: target, userInitiated: true).startStandalone()
            }
            reply(status == .Local ? "downloaded" : "downloading")
        })
    }

    static func qualityFile(_ message: Message, quality: Int?) -> TelegramMediaFile? {
        guard let quality, let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile, isHLSVideo(file: file),
              let set = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else { return nil }
        return quality == -1 ? file : set.qualityFiles[quality]?.media
    }
}

final class PeerMediaPhotosHistory {
    struct Line {
        let id: String
        let range: Range<Int>
        let gap: Int

        func messageIndex(at column: Int) -> Int? {
            guard column >= gap, column - gap < range.count else { return nil }
            return range.lowerBound + (column - gap)
        }
    }

    enum Change { case history, permissions, presentation }

    struct PublishedRows {
        let columns: Int
        let timeDifference: Int32
        let calendar: Calendar
        let rows: [Value]

        func reusable(for change: Change, columns: Int, timeDifference: Int32, calendar: Calendar) -> [Value]? {
            guard change == .presentation, self.columns == columns, self.timeDifference == timeDifference, self.calendar == calendar else { return nil }
            return rows
        }
    }

    struct Cached {
        let message: Message
        let record: LoomRecord
        let images: [String]

        var key: String { record["id"]?.asString ?? LoomMediaImages.key(message.id) }

        static func selected(_ selection: Set<MessageId>, cache: [MessageId: Cached], indexed: [String: Message]) -> LoomRecord {
            var ids = Dictionary<String, Value>(minimumCapacity: min(selection.count, indexed.count))
            if selection.count < indexed.count {
                for id in selection {
                    if let item = cache[id] { ids[item.key] = .bool(true) }
                }
            } else {
                for (key, message) in indexed where selection.contains(message.id) {
                    ids[key] = .bool(true)
                }
            }
            return LoomRecord(ids)
        }

        static func removedThumbnails(from previous: [MessageId: Cached], to current: [MessageId: Cached]) -> [String] {
            previous.flatMap { id, item in item.images.filter { current[id]?.images.contains($0) != true } }
        }
    }

    private let context: any AccountContextProtocol
    private let chatInteraction: any PeerMediaChatInteraction
    private let threadInfo: ThreadInfo?
    private let peerId: PeerId
    private let tags: MessageTags
    private let isEmbeddedInProfile: Bool
    private let page: PeerMediaPhotosPage
    private let profileTheme: Signal<PeerMediaProfileColors?, NoError>
    private let images: LoomMediaImages
    private let location = ValuePromise<ChatHistoryLocation>(ignoreRepeated: false)
    private let searchLoadMore = ValuePipe<Void>()
    private var locationValue: ChatHistoryLocation?
    private var pendingLocation: ChatHistoryLocation?
    private var pendingScheduled = false
    private var lastNavigationTime: TimeInterval = 0
    private var historyView: MessageHistoryView?
    private var messages: [Message] = []
    private var isLoading = false
    private var searchState = SearchState(state: .None, request: nil)
    private var hint = PeerMediaGridHint()
    private var lines: [Line] = []
    private var publishedRows: PublishedRows?
    private var cache: [MessageId: Cached] = [:]
    private var indexed: [String: Message] = [:]
    private var theme: PeerMediaProfileColors?
    private var cachedData: CachedPeerData?
    private var received = false
    private var size = CGSize(width: 600, height: 400)
    private var update: ((Value) -> Void)?
    private weak var view: LoomView?
    private var galleryContent: InteractionContentViewProtocol?

    init(context: any AccountContextProtocol, chatInteraction: any PeerMediaChatInteraction, threadInfo: ThreadInfo?, peerId: PeerId, tags: MessageTags, isEmbeddedInProfile: Bool, page: PeerMediaPhotosPage, profileTheme: Signal<PeerMediaProfileColors?, NoError>, images: LoomMediaImages) {
        self.context = context
        self.chatInteraction = chatInteraction
        self.threadInfo = threadInfo
        self.peerId = peerId
        self.tags = tags
        self.isEmbeddedInProfile = isEmbeddedInProfile
        self.page = page
        self.profileTheme = profileTheme
        self.images = images
    }

    private var perRowCount: Int { grid.columns }

    private var tile: Int {
        let columns = perRowCount
        return Int(ceil((size.width - CGFloat(columns * 2)) / CGFloat(columns))) + 2
    }

    private var grid: PeerMediaGridSizing { PeerMediaGridSizing(width: size.width, maximumColumns: 7) }

    weak var screen: LoomScreenController?

    func publishAction(_ value: Value) {
        guard case let .record(fields) = value, let action = fields["action"]?.asString else { return }
        let key = fields["id"]?.text ?? ""
        switch action {
        case "select": toggle(key)
        case "dragSelection":
            if let selected = fields["selected"]?.isTruthy, let view { drag(selected: selected, in: view) }
        case "open": open(key)
        case "downloads": PeerMediaUIHooks.shared.makeDownloadSearch(context)
        default:
            guard let message = message(key) else { return }
            switch action {
            case "forward": chatInteraction.forwardMessages([message])
            case "showMessage": chatInteraction.focusMessageId(message.id, state: .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
            case "delete": chatInteraction.deleteMessages([message.id])
            case "reveal":
                if let file = PeerMediaPhotoExports.qualityFile(message, quality: fields["quality"]?.asInt) {
                    showInFinder(file, account: context.account)
                }
            default: break
            }
        }
    }

    func subscribe(update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        let view = screen?.loomView
        self.view = view
        if let bounds = view?.bounds, bounds.width > 0 { size = bounds.size }
        let screen = self.screen
        var lastY: CGFloat = 0
        screen?.onScroll = { [weak self, weak screen] y, height in
            let previous = lastY
            lastY = y
            if y < previous, y <= height, self?.canPageNewer == true { screen?.handle("scrollTop") }
        }

        let previousSizeChange = view?.onFrameSizeChange
        view?.onFrameSizeChange = { [weak self] previous, current in
            previousSizeChange?(previous, current)
            self?.resize()
        }

        let disposables = DisposableSet()
        var previous = chatInteraction.presentation
        cachedData = previous.cachedData
        disposables.add((chatInteraction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            let selectionChanged = value.isSelecting != previous.isSelecting || value.selectionState?.selectedIds != previous.selectionState?.selectedIds
            let dataChanged = !PeerMediaHistorySupport.sameCachedData(value.cachedData, previous.cachedData)
            previous = value
            guard selectionChanged || dataChanged else { return }
            if dataChanged { self.cachedData = value.cachedData }
            if self.received { self.publish(change: dataChanged ? .permissions : .presentation) }
        }))

        setLocation(.Initial(count: grid.itemCount(height: size.height) + 3 * grid.columns, scrollPosition: nil))

        disposables.add((profileTheme |> deliverOnMainQueue).start(next: { [weak self] theme in
            guard let self else { return }
            self.theme = theme
            if self.received { self.publish(change: .presentation) }
        }))

        let context = self.context
        let peerId = self.peerId
        let tags = self.tags
        let threadId = threadInfo?.message.threadId
        let chatLocationInput = PeerMediaHistorySupport.chatLocationInput(context: context, peerId: peerId, threadInfo: threadInfo)
        let searchLoadMore = self.searchLoadMore.signal()
        let history: Signal<(ChatHistoryViewUpdate?, [Message]??, SearchState, TableSavingSide?), NoError> = combineLatest(page.search.get(), location.get()) |> mapToSignal { search, location in
            if !search.request.isEmpty {
                let target = SearchMessagesLocation.peer(peerId: peerId, fromId: nil, tags: tags, reactions: [], threadId: threadId, minDate: nil, maxDate: nil)
                return PeerMediaUIHooks.shared.searchMedia(context, target, search.request, searchLoadMore, 0.2) |> map { (nil, .some($0), search, nil) }
            }
            return chatHistoryViewForLocation(location, context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(tags), chatLocationInput: chatLocationInput) |> map { ($0, nil, search, location.side) }
        } |> deliverOnMainQueue

        disposables.add(history.start(next: { [weak self] update, search, searchState, _ in
            self?.apply(update, search: search, searchState: searchState)
        }))

        return { [weak self, weak screen, weak view] in
            disposables.dispose()
            view?.onFrameSizeChange = previousSizeChange
            screen?.onScroll = nil
            self?.galleryContent = nil
            self?.publishedRows = nil
            self?.update = nil
        }
    }

    static func historyMessages(_ view: MessageHistoryView?, replacing previous: MessageHistoryView?) -> [Message]? {
        if let previous, !previous.entries.isEmpty {
            guard let view, !(view.isLoading && view.entries.isEmpty) else { return nil }
        }
        return view?.entries.map(\.message) ?? []
    }

    private func apply(_ update: ChatHistoryViewUpdate?, search: [Message]??, searchState: SearchState) {
        var messages: [Message]?
        var change = Change.history
        var isLoading = false
        var view: MessageHistoryView?
        if let update {
            switch update {
            case let .Loading(_, updateType):
                isLoading = true
                if case .Generic(.FillHole) = updateType { applyHole() }
            case let .HistoryView(historyView, updateType, _, _):
                view = historyView
                isLoading = historyView.isLoading
                if case .Generic(.FillHole) = updateType { applyHole() }
            }
            messages = Self.historyMessages(view, replacing: self.searchState == searchState ? self.historyView : nil)
            if messages == nil {
                view = self.historyView
                change = .presentation
            }
        } else if let search {
            if let result = search { messages = result } else { isLoading = true }
        }
        let searchChanged = self.searchState != searchState
        self.isLoading = isLoading
        self.historyView = view
        self.searchState = searchState
        self.page.onTheTop = view?.laterId == nil
        if let messages {
            self.messages = expandSharedMediaMessages(messages.reversed(), where: sharedMediaPredicate(for: tags), reverseMedia: true)
        }
        received = true
        publish(change: change)
        if searchChanged, let loomView = self.view, let scroll = loomView.firstScroll() {
            loomView.scroll(scroll, toOffset: 0, animated: false)
        }
        page.publish(MediaSearchState(state: searchState, animated: true, isLoading: isLoading))
    }

    private func applyHole() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let value = self.locationValue else { return }
            self.setLocation(value)
        }
    }

    private func setLocation(_ location: ChatHistoryLocation) {
        self.location.set(location)
        self.locationValue = location
    }

    private func navigate(to location: ChatHistoryLocation) {
        let interval: TimeInterval = 0.2
        let elapsed = ProcessInfo.processInfo.systemUptime - lastNavigationTime
        if elapsed >= interval {
            pendingLocation = nil
            lastNavigationTime = ProcessInfo.processInfo.systemUptime
            setLocation(location)
            return
        }
        pendingLocation = location
        guard !pendingScheduled else { return }
        pendingScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (interval - elapsed)) { [weak self] in
            guard let self else { return }
            self.pendingScheduled = false
            guard let pending = self.pendingLocation else { return }
            self.pendingLocation = nil
            if pending != self.locationValue {
                self.lastNavigationTime = ProcessInfo.processInfo.systemUptime
                self.setLocation(pending)
            }
        }
    }

    private func resize() {
        guard let bounds = view?.bounds, bounds.width > 0, bounds.size != size else { return }
        let width = size.width
        size = bounds.size
        if width != size.width, received { publish(change: .presentation) }
    }

    private func pageLocation(for direction: PeerMediaHistoryDirection) -> ChatHistoryLocation? {
        guard searchState.request.isEmpty, let view = historyView else { return nil }
        return PeerMediaHistorySupport.nextLocation(
            direction: direction,
            laterId: view.laterId,
            earlierId: view.earlierId,
            holeLater: view.holeLater,
            anchorIndex: view.anchorIndex,
            currentLocation: locationValue,
            count: grid.itemCount(height: size.height) * 4,
            side: direction == .older ? .upper : .lower,
            anchorMessageIndex: {
                (direction == .newer ? self.messages.first : self.messages.last).map(MessageIndex.init)
            }
        )
    }

    var canPageNewer: Bool { pageLocation(for: .newer) != nil }

    func page(_ direction: PeerMediaHistoryDirection) {
        if let location = pageLocation(for: direction) { navigate(to: location) }
    }

    func searchMore() {
        if !searchState.request.isEmpty { searchLoadMore.putNext(()) }
    }

    func message(_ key: String?) -> Message? { key.flatMap { indexed[$0] } }

    func toggle(_ key: String) {
        guard let message = indexed[key], chatInteraction.presentation.isSelecting else { return }
        chatInteraction.toggleSelectedMessage(message.id)
    }

    func drag(selected: Bool, in view: LoomView) {
        guard chatInteraction.presentation.isSelecting, let event = Platform.current.input.nativeEvent, event.type == .leftMouseDragged, event.window === view.window else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        guard view.bounds.contains(point) else { return }
        let tile = CGFloat(self.tile)
        for line in lines {
            guard let element = view.element(id: line.id) else { continue }
            let frame = view.rect(of: element)
            guard frame.minY <= point.y, point.y < frame.maxY else { continue }
            guard point.y - frame.minY < tile else { return }
            let column = Int((point.x - frame.minX) / tile)
            guard let index = line.messageIndex(at: column), messages.indices.contains(index) else { return }
            chatInteraction.setSelectedMessage(messages[index].id, selected: selected)
            return
        }
    }

    func open(_ key: String) {
        guard let message = indexed[key], let anyMedia = message.anyMedia else { return }
        let chatInteraction = self.chatInteraction
        let supplyment = screen?.interactionContent { stableId in
            guard let entry = stableId.base as? ChatHistoryEntryId, case let .message(message) = entry else { return nil }
            return "art.\(LoomMediaImages.key(message.id))"
        }
        galleryContent = supplyment
        let parameters = PeerMediaUIHooks.shared.makeGalleryParameters(anyMedia, { [weak chatInteraction] message in
            chatInteraction?.focusMessageId(message.id, state: .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        })
        let type: PeerMediaGalleryAppearType = message.richText != nil ? .messages(messages) : tags == .photo || tags == .video ? .directory(tags) : .history
        let galleryLocation: ChatLocation = threadInfo.map { .thread($0.message) } ?? chatInteraction.chatLocation
        PeerMediaUIHooks.shared.showChatGallery(context, message, supplyment, parameters, type, true, PeerMediaHistorySupport.chatMode(threadInfo: threadInfo), galleryLocation, threadInfo?.contextHolder ?? .init(value: nil), chatInteraction.presentation.cachedData)
    }

    private func buildRows(columns: Int, timeDifference: Int32, refreshRecords: Bool) -> [Value] {
        let entries = peerMediaMonthEntries(messages: messages, perRowCount: columns, timeDifference: timeDifference, bounds: PeerMediaGridBounds(view: historyView), hint: hint)
        hint.record(entries, perRowCount: columns)

        var rows: [Value] = []
        var nextLines: [Line] = []
        let previousCache = cache
        var nextIndexed = Dictionary<String, Message>(minimumCapacity: messages.count)
        var nextCache = Dictionary<MessageId, Cached>(minimumCapacity: messages.count)
        rows.reserveCapacity(entries.count)
        nextLines.reserveCapacity(entries.count)
        var changedThumbnails: [String: LoomMediaImages.Item] = [:]
        for entry in entries {
            switch entry {
            case let .date(index):
                rows.append(.record(["id": .string("date.\(index.timestamp)"), "timestamp": .int(Int(index.timestamp)), "items": .list([])]))
            case let .line(_, stableId, items, gap):
                var firstKey: String?
                var records: [Value] = []
                records.reserveCapacity(items.count)
                for message in items {
                    let cached: Cached
                    let key: String
                    if !refreshRecords, let current = previousCache[message.id], current.message == message {
                        cached = current
                        key = cached.key
                    } else {
                        key = LoomMediaImages.key(message.id)
                        cached = record(message, key: key)
                        for image in cached.images {
                            if image == key, let item = thumbnail(message) { changedThumbnails[image] = item }
                            if image == Self.inkKey(key), let item = inkPreview(message) { changedThumbnails[image] = item }
                        }
                    }
                    if records.isEmpty { firstKey = key }
                    nextCache[message.id] = cached
                    nextIndexed[key] = message
                    records.append(.record(cached.record))
                }
                let id = "line.\(firstKey ?? LoomMediaImages.key(stableId.id))"
                let start = nextLines.last?.range.upperBound ?? 0
                nextLines.append(Line(id: id, range: start ..< start + items.count, gap: gap))
                rows.append(.record(["id": .string(id), "gap": .int(gap), "items": .list(records)]))
            }
        }
        let removedThumbnails = Cached.removedThumbnails(from: previousCache, to: nextCache)
        if !removedThumbnails.isEmpty { images.remove(removedThumbnails) }
        if !changedThumbnails.isEmpty { images.update(changedThumbnails) }
        cache = nextCache
        indexed = nextIndexed
        lines = nextLines
        return rows
    }

    private func publish(change: Change = .history) {
        guard let update else { return }
        let columns = perRowCount
        let timeDifference = Int32(context.timeDifference)
        let calendar = Calendar.current
        let rows: [Value]
        if let current = publishedRows?.reusable(for: change, columns: columns, timeDifference: timeDifference, calendar: calendar) {
            rows = current
        } else {
            rows = buildRows(columns: columns, timeDifference: timeDifference, refreshRecords: change == .permissions)
            publishedRows = PublishedRows(columns: columns, timeDifference: timeDifference, calendar: calendar, rows: rows)
        }

        let selected = chatInteraction.presentation.selectionState.map {
            Value.record(Cached.selected($0.selectedIds, cache: cache, indexed: indexed))
        }
        update(.record([
            "ready": .bool(received),
            "loading": .bool(isLoading),
            "query": .string(searchState.request),
            "selected": selected ?? .null,
            "tile": .int(tile),
            "columns": .int(columns),
            "embedded": .bool(isEmbeddedInProfile),
            "sensitiveEnabled": .bool(context.contentConfig.sensitiveContentEnabled),
            "dateColor": theme.map { .string($0.grayTextHex) } ?? .null,
            "rows": .list(rows),
        ]))
    }

    private func record(_ message: Message, key: String) -> Cached {
        let file = message.media.first as? TelegramMediaFile
        let image = message.media.first as? TelegramMediaImage
        let dimensions = image.flatMap { largestImageRepresentation($0.representations)?.dimensions }
        let isCopyProtected = message.isCopyProtected() || message.peers[message.id.peerId]?.isCopyProtected(cachedData: cachedData) == true
        let sensitive = message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings)
        let hasSpoiler = message.isMediaSpoilered
        let obscured = hasSpoiler || sensitive
        let gif = file?.isAnimated == true && file?.isVideo == true
        let spoilerThumbnail = file == nil && isEmbeddedInProfile && hasSpoiler && !message.containsSecretMedia
            && !sensitive && !isCopyProtected && image?.video == nil
        let thumbnail = (file != nil || dimensions != nil) && !gif && (!obscured || spoilerThumbnail)
        let inked = !thumbnail && obscured && (file != nil || dimensions != nil)
        let processing = message.pendingProcessingAttribute != nil
        var fields: [String: Value] = [
            "id": .string(key),
            "thumbnail": .bool(thumbnail),
            "spoiler": .bool(hasSpoiler), "secret": .bool(message.containsSecretMedia),
            "image": .bool(image != nil), "missingPreview": .bool(file?.previewRepresentations.isEmpty == true),
            "timestamp": .int(Int(message.timestamp)),
            "sensitive": .bool(sensitive),
            "inked": .bool(inked),
            "forward": .bool(canForwardMessage(message, chatInteraction: chatInteraction)),
            "delete": .bool(canDeleteMessage(message, account: context.account, chatLocation: chatInteraction.chatLocation, mode: .history) && !isRichSharedMediaItem(message)),
            "copyProtected": .bool(isCopyProtected),
            "processing": .bool(processing),
        ]
        if let file {
            fields["seconds"] = .int(Int(exactly: file.videoDuration.rounded(.towardZero)) ?? 0)
            fields["animated"] = .bool(file.isAnimated)
            fields["video"] = .bool(file.isVideo)
            fields["streamable"] = .bool(file.isStreamable)
        }
        if image?.video != nil { fields["imageVideo"] = .bool(true) }
        if obscured, let dimensions {
            fields["spoilerWidth"] = .int(Int(dimensions.width))
            fields["spoilerHeight"] = .int(Int(dimensions.height))
        }
        if let saved = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile {
            fields["media"] = .string("file")
            if !isCopyProtected && !processing {
                fields["qualities"] = PeerMediaPhotoExports.qualities(message, file: saved, context: context)
            }
        } else if message.media.contains(where: { $0 is TelegramMediaImage }) {
            fields["media"] = .string("image")
        }
        let images = thumbnail || (inked && !gif) ? [key] : []
        return Cached(message: message, record: LoomRecord(fields), images: inked ? images + [Self.inkKey(key)] : images)
    }

    private static let thumbnailQueue = Queue(name: "peer-media-thumbnails", qos: .utility)

    private static func thumbnailSignal(_ make: @escaping () -> Signal<ImageDataTransformation, NoError>) -> Signal<ImageDataTransformation, NoError> {
        deferred(make) |> runOn(thumbnailQueue)
    }

    static func inkKey(_ key: String) -> String {
        key + ".ink"
    }

    private func inkPreview(_ message: Message) -> LoomMediaImages.Item? {
        let image: TelegramMediaImage
        if let media = message.media.first as? TelegramMediaImage {
            image = media
        } else if let file = message.media.first as? TelegramMediaFile {
            image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
        } else {
            return nil
        }
        let account = context.account
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        return .init(media: image, dimensions: nil, usesSharedCache: false, signal: { scale in
            chatSecretPhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false)
        })
    }

    private func thumbnail(_ message: Message) -> LoomMediaImages.Item? {
        let account = context.account
        let secret = message.isMediaSpoilered || message.containsSecretMedia
        if let image = message.media.first as? TelegramMediaImage, let dimensions = largestImageRepresentation(image.representations)?.dimensions.size {
            let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
            let isolatesSpoiler = isEmbeddedInProfile && message.isMediaSpoilered && dimensions.width != dimensions.height
            return .init(media: image, dimensions: dimensions,
                         usesSharedCache: !isolatesSpoiler, signal: { scale in
                if secret { return chatSecretPhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false) }
                return Self.thumbnailSignal {
                    mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale, drawsPlaceholder: false)
                }
            })
        }
        guard let file = message.media.first as? TelegramMediaFile else { return nil }
        let reference = FileMediaReference.message(message: MessageReference(message), media: file)
        let dimensions = file.previewRepresentations.last?.dimensions.size ?? file.imageSize
        if secret {
            return .init(media: file, dimensions: dimensions, signal: { scale in
                chatSecretMessageVideo(account: account, fileReference: reference, scale: scale)
            })
        }
        if file.previewRepresentations.isEmpty {
            let blur = TelegramMediaImage(imageId: file.fileId, representations: [], immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
            let imageReference = ImageMediaReference.message(message: MessageReference(message), media: blur)
            return .init(media: blur, dimensions: dimensions, signal: { scale in
                Self.thumbnailSignal {
                    mediaGridMessagePhoto(account: account, imageReference: imageReference, scale: scale, drawsPlaceholder: false)
                }
            })
        }
        return .init(media: file, dimensions: dimensions, signal: { scale in
            Self.thumbnailSignal {
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
        })
    }
}
