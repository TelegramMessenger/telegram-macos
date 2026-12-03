import Cocoa
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import GalleryUI
import InlineMediaGrid
import InputDataUI
import Localization
import MessageUtils
import TelegramContext
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomTelegram
import LoomUI

public final class PeerMediaPhotosPage: PeerMediaSearchable {
    fileprivate let search = Promise<SearchState>(SearchState(state: .None, request: nil))
    private let mediaSearch = ValuePromise<MediaSearchState>(ignoreRepeated: true)
    private var isSearch = false
    public fileprivate(set) var onTheTop = true

    public init() {}

    public var mediaSearchValue: Signal<MediaSearchState, NoError> {
        mediaSearch.get()
    }

    public func toggleSearch() {
        setSearchValue(.single(SearchState(state: isSearch ? .None : .Focus, request: nil)))
    }

    public func setSearchValue(_ value: Signal<SearchState, NoError>) {
        search.set(value |> deliverOnMainQueue |> beforeNext { [weak self] in self?.isSearch = $0.state == .Focus })
    }

    fileprivate func publish(_ state: MediaSearchState) {
        mediaSearch.set(state)
    }
}

enum PeerMediaPhotosLoomLibrary {
    struct Screen {
        let libraries: LoomLibraries
        let images: LoomMediaImages
        let media: LoomNativeControlFactory
        let meta: [String: Value]
    }

    static func make(context: any AccountContextProtocol, chatInteraction: ChatInteraction, threadInfo: ThreadInfo?, peerId: PeerId, tags: MessageTags, isEmbeddedInProfile: Bool, page: PeerMediaPhotosPage, profileTheme: Signal<PeerMediaProfileColors?, NoError>) -> Screen {
        let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let history = PeerMediaPhotosHistory(context: context, chatInteraction: chatInteraction, threadInfo: threadInfo, peerId: peerId, tags: tags, isEmbeddedInProfile: isEmbeddedInProfile, page: page, profileTheme: profileTheme, images: images)
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMediaPhotos])
        libraries.implementSource("peerMediaPhotos.state") { _, call, update in
            history.subscribe(call, update: update)
        }
        libraries.implement("peerMediaPhotos.sensitivity") { _ in
            sensitivity(context)
        }
        libraries.implementAction("peerMediaPhotos.page") { args, _ in
            guard let direction = PeerMediaPhotosHistory.Direction(rawValue: args.first?.text ?? "") else { return }
            history.page(direction)
        }
        libraries.implementAction("peerMediaPhotos.searchMore") { _, _ in
            history.searchMore()
        }
        libraries.implementAction("peerMediaPhotos.select") { args, _ in
            guard let key = args.first?.text else { return }
            history.toggle(key)
        }
        libraries.implementAction("peerMediaPhotos.dragSelection") { args, call in
            guard let selected = args.first?.isTruthy, let view = call.origin as? LoomView else { return }
            history.drag(selected: selected, in: view)
        }
        libraries.implementAction("peerMediaPhotos.open") { args, call in
            guard let key = args.first?.text else { return }
            history.open(key, origin: call.origin as? NSView)
        }
        libraries.implementAction("peerMediaPhotos.verifyAge") { _, _ in
            LoomScreens.open("account.verifyage", context: context, state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))], presentation: .modal)
        }
        libraries.implementAction("peerMediaPhotos.showSensitive") { _, _ in
            _ = updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: true).start()
        }
        libraries.implementAction("peerMediaPhotos.forward") { args, _ in
            guard let message = history.message(args.first?.text) else { return }
            chatInteraction.forwardMessages([message])
        }
        libraries.implementAction("peerMediaPhotos.showMessage") { args, _ in
            guard let message = history.message(args.first?.text) else { return }
            chatInteraction.focusMessageId(nil, .init(messageId: message.id, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        }
        libraries.implementAction("peerMediaPhotos.save") { args, _ in
            guard let message = history.message(args.first?.text) else { return }
            save(message, quality: args.dropFirst().first?.asInt, context: context)
        }
        libraries.implementAction("peerMediaPhotos.delete") { args, _ in
            guard let message = history.message(args.first?.text) else { return }
            chatInteraction.deleteMessages([message.id], nil)
        }
        let analytics = tags.contains(.gif) ? "peer_info.media.gifs" : "peer_info.media.photos"
        return Screen(libraries: libraries, images: images, media: media(history, context: context, hostsSensitiveCaption: isEmbeddedInProfile && tags.contains(.photoOrVideo)), meta: ["analytics": .string(analytics)])
    }

    private static func media(_ history: PeerMediaPhotosHistory, context: any AccountContextProtocol, hostsSensitiveCaption: Bool) -> LoomNativeControlFactory {
        return { element, _ in
            let prefix = "peermedia:"
            guard element.style.image.hasPrefix(prefix), let message = history.message(String(element.style.image.dropFirst(prefix.count))) else { return nil }
            return PeerMediaPhotosCell(context: context, message: message, hostsSensitiveCaption: hostsSensitiveCaption)
        }
    }

    static func sensitivity(_ context: any AccountContextProtocol) -> Value {
        .record([
            "enabled": .bool(context.contentConfig.sensitiveContentEnabled),
            "canAdjust": .bool(context.contentConfig.canAdjustSensitiveContent),
            "needVerification": .bool(context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false)),
        ])
    }

    static func qualities(_ message: Message, file: TelegramMediaFile, context: any AccountContextProtocol) -> [Value]? {
        guard isHLSVideo(file: file), let quality = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else { return nil }
        var result: [Value] = []
        if context.isPremium, let size = file.size {
            result.append(.record(["index": .int(-1), "title": .string(L.gallery.contextOriginal + " (\(String.prettySized(with: size)))")]))
        }
        for (index, entry) in quality.qualityFiles.sorted(by: { $0.key < $1.key }).enumerated() {
            guard let size = entry.value.media.size else { continue }
            let title = "\(ChatNavigationHooks.shared.roundToStandardQuality(entry.key))p (\(String.prettySized(with: size)))"
            result.append(.record(["index": .int(index), "title": .string(title)]))
        }
        return result
    }

    private static func save(_ message: Message, quality: Int?, context: any AccountContextProtocol) {
        guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
            if let image = message.media.first(where: { $0 is TelegramMediaImage }) as? TelegramMediaImage {
                saveImageAs(image, context: context, message: message)
            }
            return
        }
        guard let quality, isHLSVideo(file: file), let set = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else {
            saveAs(file, context: context, message: message)
            return
        }
        let files = set.qualityFiles.sorted(by: { $0.key < $1.key })
        let target: TelegramMediaFile
        if quality < 0 {
            target = file
        } else if files.indices.contains(quality) {
            target = files[quality].value.media
        } else {
            return
        }
        let status = chatMessageFileStatus(context: context, message: message, file: target) |> take(1) |> deliverOnMainQueue
        _ = status.startStandalone(next: { status in
            let text: String
            if status == .Local {
                text = L.gallery.contextAlertDownloaded
            } else {
                _ = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: MessageReference(message), file: target, userInitiated: true).startStandalone()
                text = L.gallery.contextAlertDownloading
            }
            showModalText(for: context.window, text: text, callback: { _ in
                if status == .Local {
                    showInFinder(target, account: context.account)
                } else {
                    ChatHistoryUIHooks.shared.makeDownloadSearch(context)
                }
            })
        })
    }

    static func hex(_ color: NSColor) -> String {
        color.loomSRGBHex(uppercase: false)
    }
}

final class PeerMediaPhotosHistory {
    enum Direction: String {
        case newer
        case older
    }

    private struct Line {
        let key: String
        let items: [Message]
        let gap: Int
    }

    private struct Cached {
        let message: Message
        let record: Value
        let thumbnail: Bool
    }

    private let context: any AccountContextProtocol
    private let chatInteraction: ChatInteraction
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
    private var lastNavigationTime: CFTimeInterval = 0
    private var historyView: MessageHistoryView?
    private var messages: [Message] = []
    private var isLoading = false
    private var searchState = SearchState(state: .None, request: nil)
    private var hint: PeerMediaGridHint?
    private var lines: [Line] = []
    private var cache: [MessageId: Cached] = [:]
    private var indexed: [String: Message] = [:]
    private var thumbnails: Set<String> = []
    private var theme: PeerMediaProfileColors?
    private var cachedData: CachedPeerData?
    private var received = false
    private var size = CGSize(width: 600, height: 400)
    private var update: ((Value) -> Void)?
    private weak var view: LoomView?
    private var galleryContent: InteractionContentViewProtocol?

    init(context: any AccountContextProtocol, chatInteraction: ChatInteraction, threadInfo: ThreadInfo?, peerId: PeerId, tags: MessageTags, isEmbeddedInProfile: Bool, page: PeerMediaPhotosPage, profileTheme: Signal<PeerMediaProfileColors?, NoError>, images: LoomMediaImages) {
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

    private var perRowCount: Int {
        PeerMediaGridSizing(width: size.width, maximumColumns: 7).columns
    }

    private var tile: Int {
        let columns = perRowCount
        let perWidth = (size.width - CGFloat(columns * 2)) / CGFloat(columns)
        return Int(ceil(perWidth)) + 2
    }

    private func perPageCount() -> Int {
        PeerMediaGridSizing(width: size.width, maximumColumns: 7).itemCount(height: size.height) * 10
    }

    private var chatLocationInput: ChatLocationInput {
        if let threadInfo {
            return context.chatLocationInput(for: .thread(threadInfo.message), contextHolder: threadInfo.contextHolder)
        }
        return .peer(peerId: peerId, threadId: nil)
    }

    func subscribe(_ call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        let view = call.origin as? LoomView
        self.view = view
        if let bounds = view?.bounds, bounds.width > 0 {
            size = bounds.size
        }
        let screen = view.flatMap { LoomScreenController.owner(of: $0) }
        var lastY: CGFloat = 0
        screen?.onScroll = { y, height in
            let previous = lastY
            lastY = y
            if y < previous, y <= height {
                call.send("scrollTop", [])
            }
        }

        view?.postsFrameChangedNotifications = true
        let frameObserver = view.map { view in
            NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
                self?.resize()
            }
        }

        let disposables = DisposableSet()
        var previous = chatInteraction.presentation
        cachedData = previous.cachedData
        disposables.add((chatInteraction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self else { return }
            let value = update.value
            let selectionChanged = value.state != previous.state || value.selectionState?.selectedIds != previous.selectionState?.selectedIds
            let dataChanged = value.cachedData !== previous.cachedData
            previous = value
            guard selectionChanged || dataChanged else { return }
            if dataChanged {
                self.cachedData = value.cachedData
                self.cache.removeAll()
            }
            if self.received {
                self.publish()
            }
        }))

        setLocation(.Initial(count: perPageCount(), scrollPosition: nil))

        disposables.add((profileTheme |> deliverOnMainQueue).start(next: { [weak self] theme in
            guard let self else { return }
            self.theme = theme
            if self.received {
                self.publish()
            }
        }))

        let context = self.context
        let peerId = self.peerId
        let tags = self.tags
        let threadId = threadInfo?.message.threadId
        let chatLocationInput = self.chatLocationInput
        let searchLoadMore = self.searchLoadMore.signal()
        let history: Signal<(ChatHistoryViewUpdate?, [Message]??, SearchState, TableSavingSide?), NoError> = combineLatest(page.search.get(), location.get()) |> mapToSignal { search, location in
            if !search.request.isEmpty {
                return peerMediaSearchMessages(loadMore: searchLoadMore, request: { state in
                    context.engine.messages.searchMessages(location: .peer(peerId: peerId, fromId: nil, tags: tags, reactions: [], threadId: threadId, minDate: nil, maxDate: nil), query: search.request, state: state)
                    |> delay(0.2, queue: .concurrentDefaultQueue())
                }) |> map { (nil, .some($0), search, nil) }
            } else {
                return chatHistoryViewForLocation(location, context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(tags), chatLocationInput: chatLocationInput) |> map { ($0, nil, search, location.side) }
            }
        } |> deliverOnMainQueue

        disposables.add(history.start(next: { [weak self] update, search, searchState, _ in
            self?.apply(update, search: search, searchState: searchState)
        }))

        return { [weak self, weak screen] in
            disposables.dispose()
            if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
            screen?.onScroll = nil
            self?.galleryContent = nil
            self?.update = nil
        }
    }

    private func apply(_ update: ChatHistoryViewUpdate?, search: [Message]??, searchState: SearchState) {
        var messages: [Message]?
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
            messages = view?.entries.map(\.message) ?? []
        } else if let search {
            if let result = search {
                messages = result
            } else {
                isLoading = true
            }
        }
        let searchChanged = self.searchState != searchState
        self.isLoading = isLoading
        self.historyView = view
        self.searchState = searchState
        self.page.onTheTop = view?.laterId == nil
        if let messages {
            let predicate = sharedMediaPredicate(for: tags)
            self.messages = expandSharedMediaMessages(messages.reversed(), where: predicate, reverseMedia: true)
        }
        received = true
        publish()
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
        let interval: CFTimeInterval = 0.2
        let elapsed = CACurrentMediaTime() - lastNavigationTime
        if elapsed >= interval {
            pendingLocation = nil
            lastNavigationTime = CACurrentMediaTime()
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
                self.lastNavigationTime = CACurrentMediaTime()
                self.setLocation(pending)
            }
        }
    }

    private func resize() {
        guard let bounds = view?.bounds, bounds.width > 0, bounds.size.width != size.width || bounds.size.height != size.height else { return }
        let width = size.width
        size = bounds.size
        if width != size.width, received {
            publish()
        }
    }

    func page(_ direction: Direction) {
        guard searchState.request.isEmpty, let view = historyView else { return }
        var index: MessageIndex?
        switch direction {
        case .newer:
            if view.laterId != nil {
                index = lines.first?.items.first.map(MessageIndex.init)
            } else if !view.holeLater, let current = locationValue, !current.isAtUpperBound, view.anchorIndex != .upperBound {
                index = .upperBound(peerId: chatInteraction.peerId)
            }
        case .older:
            if view.earlierId != nil {
                index = lines.last?.items.last.map(MessageIndex.init)
            }
        }
        guard let index else { return }
        let location: ChatHistoryLocation = .Navigation(index: .message(index), anchorIndex: .message(index), count: perPageCount(), side: direction == .older ? .upper : .lower)
        guard location != locationValue else { return }
        navigate(to: location)
    }

    func searchMore() {
        guard !searchState.request.isEmpty else { return }
        searchLoadMore.putNext(())
    }

    func message(_ key: String?) -> Message? {
        key.flatMap { indexed[$0] }
    }

    func toggle(_ key: String) {
        guard let message = indexed[key], chatInteraction.presentation.isSelecting else { return }
        chatInteraction.update { $0.withToggledSelectedMessage(message.id) }
    }

    func drag(selected: Bool, in view: LoomView) {
        guard chatInteraction.presentation.isSelecting, let event = NSApp.currentEvent, event.type == .leftMouseDragged, event.window === view.window else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        guard view.bounds.contains(point) else { return }
        let tile = CGFloat(self.tile)
        for line in lines {
            guard let element = view.element(id: "line.\(line.key)") else { continue }
            let frame = view.rect(of: element)
            guard frame.minY <= point.y, point.y < frame.maxY else { continue }
            guard point.y - frame.minY < tile else { return }
            let column = Int((point.x - frame.minX) / tile) - line.gap
            guard line.items.indices.contains(column) else { return }
            let id = line.items[column].id
            chatInteraction.update { selected ? $0.withUpdatedSelectedMessage(id) : $0.withRemovedSelectedMessage(id) }
            return
        }
    }

    func open(_ key: String, origin: NSView?) {
        guard let message = indexed[key], message.anyMedia != nil else { return }
        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode: ChatMode
        let contextHolder: Atomic<ChatLocationContextHolder?>
        if let threadInfo {
            mode = .thread(mode: .topic(origin: threadInfo.message.effectiveTopId))
            contextHolder = threadInfo.contextHolder
        } else {
            mode = .history
            contextHolder = .init(value: nil)
        }
        let supplyment = origin.flatMap(LoomScreenController.owner(of:))?.interactionContent { stableId in
            guard let entry = stableId.base as? ChatHistoryEntryId, case let .message(message) = entry else { return nil }
            return "art.\(LoomMediaImages.key(message.id))"
        }
        galleryContent = supplyment
        let parameters = ChatMediaGalleryParameters(showMedia: { _ in }, showMessage: { [weak chatInteraction] message in
            chatInteraction?.focusMessageId(nil, .init(messageId: message.id, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        }, isWebpage: false, media: message.anyMedia!, automaticDownload: true)
        let type = sharedMediaGalleryType(for: message, fallback: .history, preparedMessages: self.messages)
        showChatGallery(context: context, message: message, supplyment, parameters, type: type, reversed: true, chatMode: mode, chatLocation: chatInteraction.chatLocation, contextHolder: contextHolder, cachedPeerData: chatInteraction.presentation.cachedData)
    }

    private func publish() {
        guard let update else { return }
        let columns = perRowCount
        let bounds = PeerMediaGridBounds(view: historyView)
        let entries = peerMediaMonthEntries(messages: messages, perRowCount: columns, timeDifference: Int32(context.timeDifference), bounds: bounds, hint: hint)
        hint = (hint ?? PeerMediaGridHint(perRowCount: columns)).recording(entries, perRowCount: columns)

        var rows: [Value] = []
        var nextLines: [Line] = []
        var nextIndexed: [String: Message] = [:]
        var nextCache: [MessageId: Cached] = [:]
        var nextThumbnails: Set<String> = []
        var changedThumbnails: [String: LoomMediaImages.Item] = [:]
        for entry in entries {
            switch entry {
            case let .date(index):
                let text = DateSelectorUtil.mediaDate.string(from: Date(timeIntervalSince1970: TimeInterval(index.timestamp))).uppercased()
                rows.append(.record(["id": .string("date.\(index.timestamp)"), "date": .string(text), "items": .list([])]))
            case let .line(_, stableId, items, _, gap):
                var records: [Value] = []
                for message in items {
                    let key = LoomMediaImages.key(message.id)
                    let cached: Cached
                    if let current = cache[message.id], current.message == message {
                        cached = current
                    } else {
                        cached = record(message, key: key)
                    }
                    nextCache[message.id] = cached
                    nextIndexed[key] = message
                    records.append(cached.record)
                    if cached.thumbnail {
                        nextThumbnails.insert(key)
                        if !thumbnails.contains(key) || cache[message.id]?.message != message, let item = thumbnail(message) {
                            changedThumbnails[key] = item
                        }
                    }
                }
                let key = LoomMediaImages.key(stableId.id)
                nextLines.append(Line(key: key, items: items, gap: gap))
                rows.append(.record(["id": .string("line.\(key)"), "date": .string(""), "gap": .int(gap), "items": .list(records)]))
            case .section:
                break
            }
        }
        images.remove(Array(thumbnails.subtracting(nextThumbnails)))
        images.update(changedThumbnails)
        thumbnails = nextThumbnails
        cache = nextCache
        indexed = nextIndexed
        lines = nextLines

        let presentation = chatInteraction.presentation
        let selecting = presentation.isSelecting
        var selected: [String: Value] = [:]
        if selecting {
            for (key, message) in nextIndexed where presentation.isSelectedMessageId(message.id) {
                selected[key] = .bool(true)
            }
        }
        update(.record([
            "ready": .bool(received),
            "loading": .bool(isLoading),
            "searching": .bool(!searchState.request.isEmpty),
            "external": .bool(false),
            "selecting": .bool(selecting),
            "selected": .record(LoomRecord(selected)),
            "tile": .int(tile),
            "columns": .int(columns),
            "transparent": .bool(isEmbeddedInProfile || theme != nil),
            "custom": .bool(theme != nil),
            "dateColor": .string(theme.map { PeerMediaPhotosLoomLibrary.hex($0.grayTextColor) } ?? ""),
            "rows": .list(rows),
        ]))
    }

    private func record(_ message: Message, key: String) -> Cached {
        let layout = MediaCellLayoutItem(message: message, frame: .zero, viewType: MediaCell.self, corners: ImageCorners(), context: context)
        let file = layout.fileMedia?.media
        let image = layout.imageMedia?.media
        let kind: String
        if let file {
            kind = file.isAnimated && file.isVideo ? "gif" : "video"
        } else if let image, largestImageRepresentation(image.representations) != nil {
            kind = "photo"
        } else {
            kind = "unsupported"
        }
        let native = kind == "gif" || (kind != "unsupported" && layout.isSpoiler)
        let title: String
        if let file, file.isAnimated {
            title = L.chat.listGIF
        } else if file?.isVideo == true {
            title = L.voiceOver.commonVideo
        } else {
            title = L.voiceOver.commonPhoto
        }
        let date = PeerMediaPhotosHistory.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))
        let isCopyProtected = message.isCopyProtected() || message.peers[message.id.peerId]?.isCopyProtected(cachedData: cachedData) == true
        let save: String
        var qualities: [Value] = []
        if isCopyProtected || message.pendingProcessingAttribute != nil {
            save = ""
        } else if let saved = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile {
            save = "file"
            qualities = PeerMediaPhotosLoomLibrary.qualities(message, file: saved, context: context) ?? []
        } else if message.media.contains(where: { $0 is TelegramMediaImage }) {
            save = "image"
        } else {
            save = ""
        }
        let sensitive = message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings)
        var fields: [String: Value] = [
            "id": .string(key),
            "art": .string(LoomMediaImages.name(key)),
            "kind": .string(kind),
            "native": .bool(native),
            "duration": .string(kind == "video" ? String.durationTransformed(elapsed: Int(file?.videoDuration ?? 0)) : ""),
            "streamable": .bool(file?.isStreamable == true),
            "live": .bool(image?.video != nil && !layout.isSecret && !layout.isSpoiler),
            "title": .string(title),
            "date": .string(date),
            "sensitive": .bool(sensitive),
            "forward": .bool(canForwardMessage(message, chatInteraction: chatInteraction)),
            "save": .string(save),
            "qualities": .list(qualities),
            "delete": .bool(canDeleteMessage(message, account: context.account, chatLocation: chatInteraction.chatLocation, mode: .history)),
        ]
        let eligibleSpoiler = native && isEmbeddedInProfile && kind == "photo" && message.isMediaSpoilered
            && !message.containsSecretMedia && !sensitive && !isCopyProtected && image?.video == nil
        let spoilerDimensions = eligibleSpoiler ? image.flatMap { largestImageRepresentation($0.representations)?.dimensions } : nil
        if let spoilerDimensions {
            fields["spoiler"] = .bool(true)
            if spoilerDimensions.width != spoilerDimensions.height {
                fields["fullTileSpoiler"] = .bool(true)
            }
        }
        return Cached(message: message, record: .record(LoomRecord(fields)), thumbnail: (!native || spoilerDimensions != nil) && kind != "unsupported")
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter
    }()

    private static let thumbnailPlaceholder = generateImage(CGSize(width: 1, height: 1), contextGenerator: { size, context in
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
    }, opaque: true, scale: 1)

    private static let thumbnailQueue = Queue(name: "peer-media-thumbnails", qos: .utility)

    private static func thumbnailSignal(on queue: Queue?, _ make: @escaping () -> Signal<ImageDataTransformation, NoError>) -> Signal<ImageDataTransformation, NoError> {
        guard let queue else { return make() }
        return deferred(make) |> runOn(queue)
    }

    private func thumbnail(_ message: Message) -> LoomMediaImages.Item? {
        let account = context.account
        let queue = isEmbeddedInProfile && tags.contains(.photoOrVideo) ? Self.thumbnailQueue : nil
        let layout = MediaCellLayoutItem(message: message, frame: .zero, viewType: MediaCell.self, corners: ImageCorners(), context: context)
        if let reference = layout.imageMedia, let dimensions = largestImageRepresentation(reference.media.representations)?.dimensions.size {
            let secret = layout.isSecret
            let isolatesSpoiler = isEmbeddedInProfile && message.isMediaSpoilered && dimensions.width != dimensions.height
            return .init(media: reference.media, dimensions: dimensions, placeholder: secret ? nil : Self.thumbnailPlaceholder,
                         usesSharedCache: !isolatesSpoiler, signal: { scale in
                if secret { return chatSecretPhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false) }
                return Self.thumbnailSignal(on: queue) {
                    mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale, drawsPlaceholder: false)
                }
            })
        }
        guard let reference = layout.fileMedia else { return nil }
        let file = reference.media
        let dimensions = file.previewRepresentations.last?.dimensions.size ?? file.imageSize
        if layout.isSecret {
            return .init(media: file, dimensions: dimensions, signal: { scale in
                chatSecretMessageVideo(account: account, fileReference: reference, scale: scale)
            })
        }
        if file.previewRepresentations.isEmpty {
            let blur = TelegramMediaImage(imageId: file.fileId, representations: [], immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
            let imageReference = layout.makeImageReference(blur)
            return .init(media: blur, dimensions: dimensions, placeholder: Self.thumbnailPlaceholder, signal: { scale in
                Self.thumbnailSignal(on: queue) {
                    mediaGridMessagePhoto(account: account, imageReference: imageReference, scale: scale, drawsPlaceholder: false)
                }
            })
        }
        return .init(media: file, dimensions: dimensions, signal: { scale in
            Self.thumbnailSignal(on: queue) {
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
        })
    }
}

private final class PeerMediaPhotosCell: LoomNativeControl {
    private let cell: MediaCell
    private let context: any AccountContextProtocol
    private let message: Message
    private var selection: Bool??

    var view: NSView { cell }

    init(context: any AccountContextProtocol, message: Message, hostsSensitiveCaption: Bool) {
        self.context = context
        self.message = message
        let layout = MediaCellLayoutItem(message: message, frame: .zero, viewType: MediaCell.self, corners: ImageCorners(), context: context)
        let type: MediaCell.Type
        if let file = layout.fileMedia?.media {
            type = file.isAnimated && file.isVideo ? MediaGifCell.self : MediaVideoCell.self
        } else {
            type = MediaPhotoCell.self
        }
        cell = type.init(frame: .zero)
        cell.isEventLess = true
        if hostsSensitiveCaption {
            cell.makeSensitiveCaption = PeerMediaSensitiveCaption.init
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let selected: Bool? = element.style.value == 0 ? nil : element.style.value == 2
        let frame = CGRect(origin: .zero, size: element.frame.size)
        let item = MediaCellLayoutItem(message: message, frame: frame, viewType: type(of: cell), corners: ImageCorners(), context: context)
        guard cell.layoutItem?.isEqual(to: item) != true || selection != .some(selected) else { return }
        selection = .some(selected)
        cell.setFrameSize(frame.size)
        cell.update(layout: item, selected: selected, context: context, animated: animated)
    }
}

private final class PeerMediaSensitiveCaption: Control {
    private static let inkInset = CGSize(width: 2, height: 3)
    private static let document = Document(
        state: [StateSlot(name: "spans", initial: .list([])), StateSlot(name: "smooth", initial: .bool(false))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.smoothFonts, .expr(1)),
            Prop(.paddingH, .constant(.double(Double(inkInset.width)))),
            Prop(.paddingV, .constant(.double(Double(inkInset.height)))),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])]
    )

    private let loom: LoomView
    private let spokenText: String

    init?(_ text: NSAttributedString) {
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural) else { return nil }
        let registry = LoomHostText(limit: 1)
        let generation = registry.register("caption", layout.withFixedColors())
        let frame = CGRect(origin: .zero, size: layout.size)
        loom = LoomView(document: Self.document, frame: frame.insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height), trust: .app,
                        startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        spokenText = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        super.init(frame: frame)
        userInteractionEnabled = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        layer?.masksToBounds = false
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.shapesOffMain = false
        addSubview(loom)
        loom.runtime.set("spans", LoomHostText.spans(id: "caption", generation: generation, text: text.string))
        refreshPresentation(force: true)
    }

    required init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, loom.runtime.value(of: "smooth") != .bool(window.backingScaleFactor == 1) {
            refreshPresentation()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshPresentation()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshPresentation()
    }

    private func refreshPresentation(force: Bool = false) {
        let filter = presentation.contentFilter
        let filterID = filter.isIdentity ? nil : AnyHashable(filter)
        let smooth = Value.bool(backingScaleFactor == 1)
        let filterChanged = loom.theme.hostTextContentFilter?.id != filterID
        let smoothingChanged = loom.runtime.value(of: "smooth") != smooth
        guard force || filterChanged || smoothingChanged else { return }
        loom.performPresentationUpdate {
            if filterChanged {
                loom.theme.hostTextContentFilter = filterID.map { LoomHostTextContentFilter(id: $0, applyBGRA: filter.applyBGRA) }
            }
            if smoothingChanged {
                loom.runtime.set("smooth", smooth)
            }
        }
        loom.updateNow()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(convert(point, from: superview)), super.hitTest(point) != nil else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && !spokenText.isEmpty
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText.isEmpty ? nil : spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}
