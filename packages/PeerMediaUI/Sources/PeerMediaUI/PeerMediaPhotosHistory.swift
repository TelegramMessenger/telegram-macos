import ChatCore
import Foundation
import SwiftSignalKit
import TelegramCore
import PlatformServices; import FoundationUtils; import TelegramTheme
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import TelegramMedia
import InputDataUI
import TelegramContext
import TelegramEngineBackend
import TelegramMediaImages
import TelegramUtils
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI

private enum PeerMediaPhotoExports {
    struct Variant: Encodable { let height: Int; let bytes: Int64? }
    struct Options: Encodable { let premium: Bool; let originalBytes: Int64?; let variants: [Variant] }

    static func qualities(_ message: EngineRawMessage, file: TelegramMediaFile, context: any AccountContextProtocol) -> Options? {
        guard isHLSVideo(file: file), let quality = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else { return nil }
        let variants = quality.qualityFiles.map { Variant(height: $0.key, bytes: $0.value.media.size) }
        return Options(premium: context.isPremium, originalBytes: file.size, variants: variants)
    }

    static func save(_ message: EngineRawMessage, quality: Int?, context: any AccountContextProtocol, reply: @escaping (String) -> Void) {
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
        downloadToShow(target, from: message, context: context, in: { context.hostWindow }) { _, isLocal, _ in reply(isLocal ? "downloaded" : "downloading") }
    }

    static func qualityFile(_ message: EngineRawMessage, quality: Int?) -> TelegramMediaFile? {
        guard let quality, let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile, isHLSVideo(file: file),
              let set = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else { return nil }
        return quality == -1 ? file : set.qualityFiles[quality]?.media
    }
}

final class PeerMediaPhotosHistory: PeerMediaScope, LoomPageBackend {
    func configuration() -> LoomScreenConfiguration {
        let analytics = tags.contains(.gif) ? "peer_info.media.gifs" : "peer_info.media.photos"
        return configuration(title: " ", meta: ["analytics": .string(analytics)], layers: { [self] element in
            let prefix = "peermedia:"
            guard element.style.image.hasPrefix(prefix) else { return nil }
            let key = String(element.style.image.dropFirst(prefix.count))
            guard let message = message(key), let file = message.media.first as? TelegramMediaFile else { return nil }
            return GifPreviewPlaybackLayer(account: context.account, reference: .message(message: MessageReference(message), media: file), playbackVisibleAncestorID: key)
        }, publish: publishAction)
    }

    private struct Page: LoomEncodableRecord {
        let ready, loading: Bool
        let query: String
        let selected: [String: Bool]?
        let embedded, sensitiveEnabled: Bool
        let section: String?
        let laterMonth, earlierMonth: Int32?
        let holeLater, holeEarlier: Bool
        let items: [Photo]
    }

    private struct Cached {
        let message: EngineRawMessage
        let record: Photo
        let images: [String]
    }

    static func selected(_ selection: Set<EngineMessage.Id>, indexed: [String: EngineRawMessage]) -> [String: Bool] {
        var ids: [String: Bool] = [:]
        for id in selection {
            let key = LoomMediaImages.key(id)
            if indexed[key] != nil { ids[key] = true }
        }
        return ids
    }

    private let location = ValuePromise<ChatHistoryLocation>(ignoreRepeated: false)
    private var locationValue: ChatHistoryLocation?
    private var pendingLocation: ChatHistoryLocation?
    private var pendingScheduled = false
    private var lastNavigationTime: CFTimeInterval = 0
    private var historyView: EngineRawMessageHistoryView?
    private var messages: [EngineRawMessage] = []
    private var isLoading = false
    private var items: [Photo] = []
    private var cache: [EngineMessage.Id: Cached] = [:]
    private var theme: ProfileColors?
    private var cachedData: EngineCachedPeerData?
    private var received = false

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.fields {
        case .sharedMedia:
            return subscribe { emit(LoomAppDataUpdate($0)) }
        case .mediaSensitivity:
            return sharedMediaSensitivity(context, emit)
        default:
            return nil
        }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .pageSharedMedia(_, let provider):
            if provider == "history" { start() }
            else if provider == "search" { searchMore() }
            else if let direction = PeerMediaHistoryDirection(rawValue: provider) { page(direction) }
            return true
        case .enableSensitiveMedia:
            context.engine.enableSensitiveMedia()
            return true
        default:
            return false
        }
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .saveSharedMedia(_, key, quality) = write.fields else { return false }
        guard let message = message(key) else {
            call.reply("")
            return true
        }
        PeerMediaPhotoExports.save(message, quality: quality, context: context) { call.reply(.string($0)) }
        return true
    }

    func start() {
        if locationValue == nil { setLocation(.Initial(count: batch, scrollPosition: nil)) }
    }

    private func publishAction(_ action: String, _ key: String, _ fields: LoomRecord) {
        switch action {
        case "select": toggle(key)
        case "dragSelection":
            if let selected = fields["selected"]?.isTruthy, let view { drag(selected: selected, in: view) }
        case "open": open(key)
        case "downloads": context.mainShell?.makeDownloadSearch()
        default:
            guard let message = message(key) else { return }
            switch action {
            case "forward": chatInteraction.forwardMessages([message])
            case "showMessage": chatInteraction.focusMessageId(nil, .init(messageId: message.id, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
            case "delete": chatInteraction.deleteMessages([message.id], nil)
            case "reveal":
                if let file = PeerMediaPhotoExports.qualityFile(message, quality: fields["quality"]?.asInt) {
                    showInFinder(file, account: context.account)
                }
            default: break
            }
        }
    }

    func subscribe(update: @escaping (Value) -> Void) -> () -> Void {
        let detach = attach(update)
        let disposables = DisposableSet()
        var previous = chatInteraction.presentation
        cachedData = previous.cachedData
        disposables.add((chatInteraction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self else { return }
            let value = update.value
            let selectionChanged = value.isSelecting != previous.isSelecting || value.selectionState?.selectedIds != previous.selectionState?.selectedIds
            let dataChanged = !PeerMediaHistorySupport.sameCachedData(value.cachedData, previous.cachedData)
            previous = value
            guard selectionChanged || dataChanged else { return }
            if dataChanged { self.cachedData = value.cachedData }
            if dataChanged { self.refresh(force: true) }
            if self.received { self.publish() }
        }))

        disposables.add((profileTheme |> deliverOnMainQueue).start(next: { [weak self] theme in
            guard let self else { return }
            self.theme = theme
            if self.received { self.publish() }
        }))

        let context = self.context
        let peerId = self.peerId
        let tags = self.tags
        let chatLocationInput = self.chatLocationInput
        let history = page.search.get() |> deliverOnMainQueue |> mapToSignal { [weak self] search -> Signal<Void, NoError> in
            guard let self else { return .complete() }
            self.pendingLocation = nil
            let changed = self.searchState.request != search.request
            self.searchState = search
            if changed { self.apply(nil, loading: true, reset: true) }
            if !search.request.isEmpty {
                return searchMessages(search.request, photos: true) |> map { [weak self] messages in self?.apply(messages, loading: messages == nil) }
            }
            return self.location.get() |> mapToSignal { location in
                chatHistoryViewForLocation(location, context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(tags), chatLocationInput: chatLocationInput)
                |> deliverOnMainQueue
            } |> map { [weak self] update in
                guard let self else { return }
                switch update {
                case let .Loading(_, type):
                    if case .Generic(.FillHole) = type { self.applyHole() }
                    self.apply(nil, loading: true)
                case let .HistoryView(view, type, _, _):
                    if case .Generic(.FillHole) = type { self.applyHole() }
                    let messages = Self.historyMessages(view, replacing: self.historyView)
                    if messages != nil { self.historyView = view }
                    self.apply(messages, loading: view.isLoading)
                }
            }
        }
        disposables.add(history.start())
        return { [weak self] in
            disposables.dispose()
            detach()
            self?.galleryContent = nil
            self?.pendingLocation = nil
            self?.update = nil
        }
    }

    static func historyMessages(_ view: EngineRawMessageHistoryView?, replacing previous: EngineRawMessageHistoryView?) -> [EngineRawMessage]? {
        if let previous, !previous.entries.isEmpty {
            guard let view, !(view.isLoading && view.entries.isEmpty) else { return nil }
        }
        return view?.entries.map(\.message) ?? []
    }

    private func apply(_ next: [EngineRawMessage]?, loading: Bool, reset: Bool = false) {
        page.measure(view, messages: indexed)
        if reset { historyView = nil }
        if let next = next ?? (reset ? [] : nil) {
            messages = expandSharedMediaMessages(next.reversed(), where: sharedMediaPredicate(for: tags), reverseMedia: true)
            refresh(force: false)
        }
        isLoading = loading
        received = true
        page.onTheTop = historyView?.laterId == nil
        publish()
        page.publish(MediaSearchState(state: searchState, animated: true, isLoading: loading))
    }

    private func applyHole() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.update != nil, self.searchState.request.isEmpty, let value = self.locationValue else { return }
            self.setLocation(value)
        }
    }

    private func setLocation(_ location: ChatHistoryLocation) {
        self.locationValue = location
        self.location.set(location)
    }

    private func navigate(to location: ChatHistoryLocation) {
        let interval: CFTimeInterval = 0.2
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

    private func pageLocation(for direction: PeerMediaHistoryDirection) -> ChatHistoryLocation? {
        guard searchState.request.isEmpty, let view = historyView else { return nil }
        return PeerMediaHistorySupport.nextLocation(
            direction: direction,
            laterId: view.laterId,
            earlierId: view.earlierId,
            holeLater: view.holeLater,
            anchorIndex: view.anchorIndex,
            currentLocation: locationValue,
            count: batch,
            side: direction == .older ? .upper : .lower,
            anchorMessageIndex: {
                (direction == .newer ? view.entries.last?.message : view.entries.first?.message).map(EngineMessage.Index.init)
            }
        )
    }

    func page(_ direction: PeerMediaHistoryDirection) {
        if let location = pageLocation(for: direction) { navigate(to: location) }
    }

    func searchMore() {
        if !searchState.request.isEmpty { searchLoadMore.putNext(()) }
    }

    func message(_ key: String?) -> EngineRawMessage? { key.flatMap { indexed[$0] } }

    func toggle(_ key: String) {
        guard let message = indexed[key], chatInteraction.presentation.isSelecting else { return }
        chatInteraction.update { $0.withToggledSelectedMessage(message.id) }
    }

    func drag(selected: Bool, in view: LoomView) {
        guard chatInteraction.presentation.isSelecting, let event = Platform.current.input.currentEvent, event.kind == .mouseDragged, event.hostWindow === view.hostWindow else { return }
        let point = view.point(event.locationInWindow, fromHost: nil)
        guard view.bounds.contains(point) else { return }
        var hit: EngineMessage.Id?
        view.firstScroll()?.forEachDescendant { element in
            if hit == nil, let message = self.indexed[element.style.id], view.rect(of: element).contains(point) { hit = message.id }
        }
        if let hit { chatInteraction.update { selected ? $0.withUpdatedSelectedMessage(hit) : $0.withRemovedSelectedMessage(hit) } }
    }

    func open(_ key: String) {
        guard let message = indexed[key], message.anyMedia != nil else { return }
        let chatInteraction = self.chatInteraction
        let supplyment = screen?.interactionContent { stableId in
            guard let entry = stableId.base as? ChatHistoryEntryId, case let .message(message) = entry else { return nil }
            return "art.\(LoomMediaImages.key(message.id))"
        }
        galleryContent = supplyment
        let type: GalleryAppearType = message.richText != nil ? .messages(messages) : tags == .photo || tags == .video ? .directory(tags) : .history
        let galleryLocation: ChatLocation = threadInfo.map { .thread($0.message) } ?? chatInteraction.chatLocation
        context.openGallery(.message(message, type: type, reversed: true, mode: PeerMediaHistorySupport.chatMode(threadInfo: threadInfo), location: galleryLocation,
                                     holder: threadInfo?.contextHolder, cachedData: chatInteraction.presentation.cachedData), from: supplyment, interactions: GalleryMessageInteractions { [weak chatInteraction] message in
            chatInteraction?.focusMessageId(nil, .init(messageId: message.id, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        })
    }

    private func month(_ timestamp: Int32) -> Int32 {
        peerMediaDateId(timestamp, timeDifference: context.timeDifference)
    }

    private func refresh(force: Bool) {
        var next: [EngineMessage.Id: Cached] = [:]
        var changed: [String: LoomMediaImages.Item] = [:]
        indexed.removeAll(keepingCapacity: true)
        items = messages.map { message in
            let key = LoomMediaImages.key(message.id)
            indexed[key] = message
            if !force, let current = cache[message.id], current.message == message, current.record.month == month(message.timestamp) {
                next[message.id] = current
                return current.record
            }
            let item = record(message, key: key)
            for image in item.images { changed[image] = image == key ? thumbnail(message) : inkPreview(message) }
            next[message.id] = item
            return item.record
        }
        let removed = cache.flatMap { id, item in item.images.filter { next[id]?.images.contains($0) != true } }
        if !removed.isEmpty { images.remove(removed) }
        if !changed.isEmpty { images.update(changed) }
        cache = next
    }

    private func publish() {
        let selected = chatInteraction.presentation.selectionState.map {
            Self.selected($0.selectedIds, indexed: indexed)
        }
        update?(Page(ready: received, loading: isLoading, query: searchState.request, selected: selected,
            embedded: isEmbeddedInProfile, sensitiveEnabled: context.contentConfig.sensitiveContentEnabled,
            section: theme.map { PeerMediaListPresentation.hex($0.grayTextColor).text },
            laterMonth: historyView?.laterId.map { month($0.timestamp) }, earlierMonth: historyView?.earlierId.map { month($0.timestamp) },
            holeLater: historyView?.holeLater ?? false, holeEarlier: historyView?.holeEarlier ?? false, items: items).loomValue)
    }

    private func record(_ message: EngineRawMessage, key: String) -> Cached {
        let file = message.media.first as? TelegramMediaFile
        let image = message.media.first as? TelegramMediaImage
        let dimensions = image.flatMap { largestImageRepresentation($0.representations)?.dimensions }
        let isCopyProtected = message.isCopyProtected(cachedData: cachedData)
        let item = MediaGridItem(message: message, context: context)
        let hasSpoiler = message.isMediaSpoilered
        let obscured = item.isSpoiler
        let gif = file?.isAnimated == true && file?.isVideo == true
        let hasPreview = file != nil || dimensions != nil
        let processing = message.pendingProcessingAttribute != nil
        let saved = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile
        let facts = Photo(id: key, messageId: message.id.id, timestamp: message.timestamp, month: month(message.timestamp), spoiler: hasSpoiler,
            secret: message.containsSecretMedia, image: dimensions != nil,
            sensitive: item.isSensitive, forward: canForwardMessage(message, chatInteraction: chatInteraction),
            delete: canDeleteMessage(message, account: context.account, chatLocation: chatInteraction.chatLocation, mode: .history) && !isRichSharedMediaItem(message),
            copyProtected: isCopyProtected, processing: processing, animated: file?.isAnimated, video: file?.isVideo,
            streamable: file?.isStreamable, imageVideo: image?.video != nil,
            seconds: file.map { Int(exactly: $0.videoDuration.rounded(.towardZero)) ?? 0 },
            spoilerWidth: obscured ? dimensions?.width : nil, spoilerHeight: obscured ? dimensions?.height : nil,
            media: saved != nil ? "file" : message.media.contains(where: { $0 is TelegramMediaImage }) ? "image" : nil,
            qualities: isCopyProtected || processing ? nil : saved.flatMap { PeerMediaPhotoExports.qualities(message, file: $0, context: context) })
        let images = hasPreview && !gif ? [key] : []
        return Cached(message: message, record: facts, images: hasPreview && obscured ? images + [Self.inkKey(key)] : images)
    }

    private struct Photo: Encodable {
        let id: String
        let messageId, timestamp, month: Int32
        let spoiler, secret, image, sensitive, forward, delete, copyProtected, processing: Bool
        let animated, video, streamable: Bool?
        let imageVideo: Bool
        let seconds: Int?
        let spoilerWidth, spoilerHeight: Int32?
        let media: String?
        let qualities: PeerMediaPhotoExports.Options?
    }

    private static let thumbnailQueue = Queue(name: "peer-media-thumbnails", qos: .utility)

    private static func thumbnailSignal(_ make: @escaping () -> Signal<ImageDataTransformation, NoError>) -> Signal<ImageDataTransformation, NoError> {
        deferred(make) |> runOn(thumbnailQueue)
    }

    static func inkKey(_ key: String) -> String {
        key + ".ink"
    }

    private func inkPreview(_ message: EngineRawMessage) -> LoomMediaImages.Item? {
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

    private func thumbnail(_ message: EngineRawMessage) -> LoomMediaImages.Item? {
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
