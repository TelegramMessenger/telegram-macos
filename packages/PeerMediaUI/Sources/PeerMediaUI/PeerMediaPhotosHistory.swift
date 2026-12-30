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
    case image(TelegramMediaImage)
    case file(TelegramMediaFile)
    case download(TelegramMediaFile)

    struct Variant: Encodable { let height: Int; let bytes: Int64? }
    struct Options: Encodable {
        let originalBytes: Int64?
        let variants: [Variant]
    }

    static func qualities(_ message: EngineRawMessage, file: TelegramMediaFile) -> Options? {
        guard isHLSVideo(file: file),
              let quality = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else {
            return nil
        }
        let variants = quality.qualityFiles.map { Variant(height: $0.key, bytes: $0.value.media.size) }
        return Options(originalBytes: file.size, variants: variants)
    }

    static func target(_ message: EngineRawMessage, quality: Int?) -> Self? {
        guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
            let image = message.media.first(where: { $0 is TelegramMediaImage }) as? TelegramMediaImage
            return image.map(Self.image)
        }
        guard let quality, isHLSVideo(file: file),
              let set = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) else {
            return .file(file)
        }
        let target = quality == -1 ? file : set.qualityFiles[quality]?.media
        return target.map(Self.download)
    }
}

final class PeerMediaPhotosHistory: PeerMediaScope, LoomPageBackend {
    func configuration() -> LoomScreenConfiguration {
        let analytics = tags.contains(.gif) ? "peer_info.media.gifs" : "peer_info.media.photos"
        return configuration(title: " ", meta: ["analytics": .string(analytics)], layers: { [self] element in
            let prefix = "peermedia:"
            guard element.style.image.hasPrefix(prefix) else { return nil }
            let key = String(element.style.image.dropFirst(prefix.count))
            guard let message = indexed[key], let file = message.media.first as? TelegramMediaFile else { return nil }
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
            if provider == "history", locationValue == nil {
                setLocation(.Initial(count: batch, scrollPosition: nil))
            } else if provider == "search", !searchState.request.isEmpty {
                searchLoadMore.putNext(())
            } else if let direction = PeerMediaHistoryDirection(rawValue: provider), let target = pageLocation(for: direction) {
                navigate(to: target)
            }
        case .enableSensitiveMedia:
            context.engine.enableSensitiveMedia()
        default:
            return false
        }
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .saveSharedMedia(_, key, quality) = write.fields else { return false }
        if let message = indexed[key], let target = PeerMediaPhotoExports.target(message, quality: quality) {
            switch target {
            case let .image(image):
                saveImageAs(image, context: context, message: message)
            case let .file(file):
                saveAs(file, context: context, message: message)
            case let .download(file):
                call.waiveTimeout()
                downloadToShow(file, from: message, context: context, in: { [context] in context.hostWindow }, ended: { call.reply("") }) { _, isLocal, _ in
                    call.reply(.string(isLocal ? "downloaded" : "downloading"))
                }
                return true
            }
        }
        call.reply("")
        return true
    }

    private func publishAction(_ action: String, _ key: String, _ fields: LoomRecord) {
        switch action {
        case "dragSelection":
            if let selected = fields["selected"]?.isTruthy, let view {
                drag(selected: selected, in: view)
            }
        case "downloads":
            context.mainShell?.makeDownloadSearch()
        default:
            guard let message = indexed[key] else { return }
            switch action {
            case "open":
                guard message.anyMedia != nil else { return }
                let type: GalleryAppearType = message.richText != nil ? .messages(messages) : tags == .photo || tags == .video ? .directory(tags) : .history
                presentSharedGallery(message, grid: type)
            case "reveal":
                if case let .download(file)? = PeerMediaPhotoExports.target(message, quality: fields["quality"]?.asInt) {
                    showInFinder(file, account: context.account)
                }
            default:
                messageAction(action, on: message, grid: true)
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

        let history = page.search.get() |> deliverOnMainQueue |> mapToSignal { [weak self, context, peerId, tags, chatLocationInput] search -> Signal<Void, NoError> in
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
            let media = MediaGridItem(message: message, context: context)
            let item = record(media, key: key)
            for image in item.images {
                changed[image] = thumbnail(media, ink: image != key)
            }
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

    private func record(_ item: MediaGridItem, key: String) -> Cached {
        let message = item.message
        let file = message.media.first as? TelegramMediaFile
        let image = message.media.first as? TelegramMediaImage
        let dimensions = image.flatMap { largestImageRepresentation($0.representations)?.dimensions }
        let isCopyProtected = message.isCopyProtected(cachedData: cachedData)
        let hasSpoiler = message.isMediaSpoilered
        let obscured = item.isSpoiler
        let gif = file?.isAnimated == true && file?.isVideo == true
        let hasPreview = file != nil || dimensions != nil
        let processing = message.pendingProcessingAttribute != nil
        let saved = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile
        let facts = Photo(id: key, messageId: message.id.id, timestamp: message.timestamp, month: month(message.timestamp), spoiler: hasSpoiler,
            secret: message.containsSecretMedia, image: dimensions != nil,
            sensitive: item.isSensitive, forward: canForwardMessage(message, chatInteraction: chatInteraction),
            delete: canDeleteMessage(message, account: context.account, chatLocation: chatInteraction.chatLocation, mode: .history),
            copyProtected: isCopyProtected, processing: processing, rich: isRichSharedMediaItem(message),
            animated: file?.isAnimated, video: file?.isVideo,
            streamable: file?.isStreamable, imageVideo: image?.video != nil,
            seconds: file.map { Int(exactly: $0.videoDuration.rounded(.towardZero)) ?? 0 },
            spoilerWidth: obscured ? dimensions?.width : nil, spoilerHeight: obscured ? dimensions?.height : nil,
            hasFile: saved != nil,
            hasImage: message.media.contains(where: { $0 is TelegramMediaImage }),
            qualities: isCopyProtected || processing ? nil : saved.flatMap { PeerMediaPhotoExports.qualities(message, file: $0) })
        let images = hasPreview && !gif ? [key] : []
        return Cached(message: message, record: facts, images: hasPreview && obscured ? images + [key + ".ink"] : images)
    }

    private struct Photo: Encodable {
        let id: String
        let messageId, timestamp, month: Int32
        let spoiler, secret, image, sensitive, forward, delete, copyProtected, processing: Bool
        let rich: Bool
        let animated, video, streamable: Bool?
        let imageVideo: Bool
        let seconds: Int?
        let spoilerWidth, spoilerHeight: Int32?
        let hasFile: Bool
        let hasImage: Bool
        let qualities: PeerMediaPhotoExports.Options?
    }

    private static let thumbnailQueue = Queue(name: "peer-media-thumbnails", qos: .utility)

    private static func thumbnailSignal(_ make: @escaping () -> Signal<ImageDataTransformation, NoError>) -> Signal<ImageDataTransformation, NoError> {
        deferred(make) |> runOn(thumbnailQueue)
    }

    private func thumbnail(_ item: MediaGridItem, ink: Bool) -> LoomMediaImages.Item? {
        let account = context.account
        let photo = item.imageMedia
        let video = item.fileMedia
        let dimensions = photo.flatMap { largestImageRepresentation($0.media.representations)?.dimensions.size }
            ?? video?.media.previewRepresentations.last?.dimensions.size ?? video?.media.imageSize
        let secret = item.isSecret
        if !ink, let video, secret || !video.media.previewRepresentations.isEmpty {
            return .init(media: video.media, dimensions: dimensions, signal: { scale in
                if secret {
                    return chatSecretMessageVideo(account: account, fileReference: video, scale: scale)
                }
                return Self.thumbnailSignal {
                    chatMessageVideo(account: account, fileReference: video, scale: scale)
                }
            })
        }
        let still = photo ?? video.map { reference in
            let file = reference.media
            return item.makeImageReference(TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations,
                immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: []))
        }
        guard let still else { return nil }
        let isolated = photo != nil && isEmbeddedInProfile && item.message.isMediaSpoilered && dimensions?.width != dimensions?.height
        return .init(media: still.media, dimensions: ink ? nil : dimensions, usesSharedCache: !ink && !isolated, signal: { scale in
            if ink || secret {
                return chatSecretPhoto(account: account, imageReference: still, scale: scale, synchronousLoad: false)
            }
            return Self.thumbnailSignal {
                mediaGridMessagePhoto(account: account, imageReference: still, scale: scale, drawsPlaceholder: false)
            }
        })
    }
}
