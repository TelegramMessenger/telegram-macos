import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import TelegramTheme
import TelegramMedia
import TelegramMediaUtils
import FoundationUtils
import Localization
import TGUIKit
import InputDataUI
import AudioPlayerCore
import InAppSettings
import HiddenChats
import ChatModeTypes
import InlineMediaGrid
import LoomCore
import LoomTelegram
import LoomUI

enum StorageUsageMediaListLoomLibrary {
    typealias UpdateState = ((StorageUsageUIState) -> StorageUsageUIState) -> StorageUsageUIState

    private struct Item {
        let message: Message
        let layout: MediaCellLayoutItem?
        let record: LoomRecord
    }

    static func make(context: any AccountContextProtocol, tag: StorageUsageCollection, state: Signal<StorageUsageUIState, NoError>, updateState: @escaping UpdateState, refreshStorageStats: @escaping () -> Void) -> (state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, images: LoomMediaImages) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        var items: [Item] = []
        var indexed: [String: Item] = [:]
        var thumbnails: Set<String> = []

        func eligible(_ message: Message, in state: StorageUsageUIState) -> Bool {
            !state.cleared && !state.ignoreMsgIds.contains(message.id) && state.visibility.isVisible(message.id.peerId)
                && state._messages[message.id] != nil && state.msgSizes[message.id] != nil
        }

        func message(_ args: [Value]) -> Message? {
            guard let key = args.first?.text, let item = indexed[key], eligible(item.message, in: updateState({ $0 })) else { return nil }
            return item.message
        }

        func select(_ message: Message, enterEditing: Bool = false, selected: Bool? = nil) {
            _ = updateState { state in
                guard (state.editing || enterEditing), eligible(message, in: state) else { return state }
                var state = state
                state.editing = true
                if selected ?? !state.selectedMessages.contains(message.id) {
                    state.selectedMessages.insert(message.id)
                } else {
                    state.selectedMessages.remove(message.id)
                }
                return state
            }
        }

        libraries.implementSource("storageMedia.items") { _, _, update in
            let prepared = state |> deliverOnPrepareQueue |> map { state in
                (makeItems(state, tag: tag, context: context), state.editing)
            } |> deliverOnMainQueue
            let disposable = prepared.start(next: { next, editing in
                var nextIndex: [String: Item] = [:]
                var nextThumbnails: Set<String> = []
                var changedThumbnails: [String: LoomMediaImages.Item] = [:]
                for item in next {
                    let key = LoomMediaImages.key(item.message.id)
                    nextIndex[key] = item
                    let isThumbnail = item.record["art"]?.text.isEmpty == false && item.layout?.isSpoiler != true
                    if isThumbnail {
                        nextThumbnails.insert(key)
                        if !thumbnails.contains(key) || indexed[key]?.message != item.message {
                            changedThumbnails[key] = thumbnail(item, context: context)
                        }
                    }
                }
                items = next
                indexed = nextIndex
                images.remove(Array(thumbnails.subtracting(nextThumbnails)))
                images.update(changedThumbnails)
                thumbnails = nextThumbnails
                update(.record(["ready": .bool(true), "editing": .bool(editing), "items": .list(items.map { .record($0.record) })]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("storageMedia.select") { args, _ in
            guard let key = args.first?.text, let item = indexed[key] else { return }
            switch args.dropFirst().first?.text {
            case "select": select(item.message, enterEditing: true, selected: true)
            case "toggle": select(item.message)
            default: break
            }
        }
        libraries.implementAction("storageMedia.dragSelection") { args, call in
            guard tag == .media, args.count == 3, let columns = args[0].asInt, (1...4).contains(columns),
                  let tile = args[1].asDouble, tile > 0, tile <= 600, let view = call.origin as? LoomView,
                  let grid = view.element(id: "grid"), let event = NSApp.currentEvent, event.type == .leftMouseDragged,
                  event.window === view.window else { return }
            let frame = view.rect(of: grid)
            let point = view.convert(event.locationInWindow, from: nil)
            guard frame.contains(point), view.bounds.contains(point) else { return }
            let x = point.x - frame.minX
            let y = point.y - frame.minY
            let column = Int(x / tile)
            let row = Int(y / (tile + 1))
            let index = row * columns + column
            guard column < columns, y - Double(row) * (tile + 1) < tile, items.indices.contains(index) else { return }
            select(items[index].message, selected: args[2].isTruthy)
        }
        libraries.implementAction("storageMedia.preview") { args, call in
            guard let message = message(args) else { return }
            let gallery = (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))?.interactionContent { stableId in
                guard let entry = stableId.base as? ChatHistoryEntryId, case let .message(message) = entry else { return nil }
                return "art.\(LoomMediaImages.key(message.id))"
            }
            if tag == .media {
                AppActions.perform(.dataUsageShowChatGallery, context, (message, gallery))
            } else if tag == .files, let file = message.anyMedia as? TelegramMediaFile {
                if file.isGraphicFile {
                    AppActions.perform(.dataUsageShowChatGallery, context, (message, gallery))
                } else {
                    AppActions.perform(.dataUsageShowQuickLookPreview, context, (file, .message(message), gallery))
                }
            }
        }
        libraries.implementAction("storageMedia.startAudio") { args, _ in
            guard tag == .music || tag == .voice, let message = message(args), let file = message.anyMedia as? TelegramMediaFile else { return }
            if let player = DataUsageHooks.shared.getAudioPlayer(context), player.currentSong?.entry.isEqual(to: message) == true {
                _ = player.playOrPause()
                return
            }
            let track: (String, String)
            if file.isVoice {
                track = (L.storageUsage.mediaVoice, message.author?.displayTitle ?? "")
            } else if file.isInstantVideo {
                track = (L.storageUsage.mediaVideoMessage, message.author?.displayTitle ?? "")
            } else {
                track = file.musicText
            }
            let wrapper = APSingleWrapper(resource: file.resource, name: track.0, performer: track.1, duration: file.duration, id: ChatHistoryEntryId.message(message))
            let player = APSingleResourceController(context: context, wrapper: wrapper, streamable: true, volume: FastSettings.volumeRate)
            DataUsageHooks.shared.showInlineAudioPlayer(player, context)
            player.start()
        }
        libraries.implementAction("storageMedia.showInChat") { args, _ in
            guard let message = message(args), let peer = message.peers[message.id.peerId] else { return }
            if TelegramUtilsHooks.shared.peerIsForum(peer), let threadId = message.threadId {
                AppActions.perform(.dataUsageOpenForum, context, (message.id.peerId, true, threadId))
            } else {
                confirmLockdownChatNavigation(context: context, peerId: message.id.peerId) {
                    if let controller = AppActions.perform(.dataUsageMakeChatAdditionController, context, (.peer(message.id.peerId), message.id)) {
                        context.bindings.rootNavigation().push(controller)
                    }
                }
            }
        }
        libraries.implementAction("storageMedia.clear") { args, call in
            guard let message = message(args) else { return }
            let bytes = updateState { $0 }.allStats?.peers[message.id.peerId]?.stats.msgSizes[message.id] ?? 0
            _ = updateState { state in
                var state = state
                state.ignoreMsgIds.insert(message.id)
                state.selectedMessages.remove(message.id)
                state.selectedPeers = .init()
                return state
            }
            _ = context.engine.resources.clearStorage(messages: [EngineMessage(message)]).start(completed: refreshStorageStats)
            if bytes > 0 {
                call.send("cleared", [.string(String.prettySized(with: bytes, round: true))])
            }
        }
        let media: LoomNativeControlFactory = { element, _ in
            let prefix = "storage-spoiler:"
            guard element.style.image.hasPrefix(prefix),
                  let item = indexed[String(element.style.image.dropFirst(prefix.count))], item.layout?.isSpoiler == true else { return nil }
            return StorageUsageSpoilerMedia(context: context, message: item.message, sizeLabel: item.record["size"]?.text ?? "", playable: item.record["playable"]?.isTruthy == true)
        }
        let layers: LoomHostedLayerFactory = { element in
            let prefix = "storage-video:"
            guard element.style.image.hasPrefix(prefix),
                  let item = indexed[String(element.style.image.dropFirst(prefix.count))],
                  let file = item.message.anyMedia as? TelegramMediaFile, file.isInstantVideo else { return nil }
            return StorageUsageInstantVideo(account: context.account, message: item.message, file: file)
        }
        let tab: String
        switch tag {
        case .media: tab = "media"
        case .music: tab = "music"
        case .voice: tab = "voice"
        default: tab = "files"
        }
        return (["tab": .string(tab)], libraries, media, layers, images)
    }

    private static func makeItems(_ state: StorageUsageUIState, tag: StorageUsageCollection, context: any AccountContextProtocol) -> [Item] {
        let date = makeNewDateFormatter()
        date.dateStyle = tag == .media ? .long : .short
        date.timeStyle = .short
        let sorted: [(Message, Int64)] = state.messageList(for: tag).compactMap { message in
            state.msgSizes[message.id].map { (message, $0) }
        }.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.id > rhs.0.id : lhs.1 > rhs.1
        }
        return sorted.map { message, size -> Item in
            let file = message.anyMedia as? TelegramMediaFile
            let instantVideo = file?.isInstantVideo == true
            let audio = tag != .media && (instantVideo || file?.isMusic == true || file?.isVoice == true)
            let layout = tag == .media ? MediaCellLayoutItem(message: message, frame: .zero, viewType: MediaCell.self, corners: ImageCorners(), context: context) : nil
            let kind: String
            var name: String?
            if tag == .media {
                kind = file?.isAnimated == true ? "gif" : file?.isVideo == true ? "video" : "photo"
            } else if message.anyMedia is TelegramMediaImage {
                kind = "photo"
            } else if let file, file.isMusic {
                kind = "music"
                name = file.musicText.0
            } else if file?.isVoice == true {
                kind = "voice"
            } else if instantVideo {
                kind = "videoMessage"
            } else if file?.isVideo == true {
                kind = "video"
            } else {
                kind = "file"
                name = file?.fileName
            }
            let key = LoomMediaImages.key(message.id)
            let fields: [String: Value] = [
                "id": .string(key),
                "kind": .string(kind),
                "name": name.map(Value.string) ?? .null,
                "date": .string(date.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))),
                "size": .string(String.prettySized(with: size, round: true)),
                "art": .string(audio ? "" : LoomMediaImages.name(key)),
                "audio": .bool(audio),
                "instantVideo": .bool(instantVideo),
                "playable": .bool(file?.isVideo == true || instantVideo),
                "spoiler": .bool(layout?.isSpoiler == true),
                "picked": .bool(state.selectedMessages.contains(message.id)),
            ]
            return Item(message: message, layout: layout, record: LoomRecord(fields))
        }
    }

    private static func thumbnail(_ item: Item, context: any AccountContextProtocol) -> LoomMediaImages.Item? {
        let account = context.account
        guard let layout = item.layout else {
            let fileName: String
            switch item.record["kind"]?.asString {
            case "photo": fileName = L.storageUsage.mediaPhoto
            case "video": fileName = L.storageUsage.mediaVideo
            default: fileName = item.record["name"]?.asString ?? L.storageUsage.mediaFile
            }
            return .messageThumbnail(account: account, message: item.message, fileName: fileName, autoFetchFullSize: false)
        }
        if let reference = layout.imageMedia, let dimensions = largestImageRepresentation(reference.media.representations)?.dimensions.size {
            return .init(media: reference.media, dimensions: dimensions, signal: { scale in
                if layout.isSecret { return chatSecretPhoto(account: account, imageReference: reference, scale: scale) }
                return mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale)
            })
        }
        if let reference = layout.fileMedia {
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
                return .init(media: blur, dimensions: dimensions, signal: { scale in
                    mediaGridMessagePhoto(account: account, imageReference: imageReference, scale: scale)
                })
            }
            return .init(media: file, dimensions: dimensions, signal: { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            })
        }
        return nil
    }
}

private final class StorageUsageSpoilerMedia: LoomNativeControl {
    private let cell = StorageMediaCell(frame: .zero)
    private let context: any AccountContextProtocol
    private let message: Message
    private let label: LoomHostTextLayout?
    private let playable: Bool
    private var selection: Bool?

    var view: NSView { cell }

    init(context: any AccountContextProtocol, message: Message, sizeLabel: String, playable: Bool) {
        self.context = context
        self.message = message
        self.playable = playable
        let text = NSAttributedString.initialize(string: sizeLabel, color: .white, font: .normal(10))
        label = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
        cell.isEventLess = true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let selected: Bool? = element.style.value == 0 ? nil : element.style.value == 2
        let frame = CGRect(origin: .zero, size: element.frame.size)
        let radii: LoomRecord
        if case let .record(value) = element.style.corners {
            radii = value
        } else {
            radii = LoomRecord([:])
        }
        let corners = ImageCorners(topLeft: .Corner(0), topRight: .Corner(0),
                                   bottomLeft: .Corner(radii["bottomLeading"]?.asDouble ?? 0),
                                   bottomRight: .Corner(radii["bottomTrailing"]?.asDouble ?? 0))
        let item = MediaCellLayoutItem(message: message, frame: frame, viewType: MediaCell.self, corners: corners, context: context)
        guard cell.layoutItem?.isEqual(to: item) != true || selection != selected else { return }
        selection = selected
        cell.update(layout: item, selected: selected, context: context, animated: animated)
        cell.updateSize(label, playable: playable, animated: animated)
    }
}

private final class StorageUsageInstantVideo: LoomHostedLayer {
    let layer = CALayer()
    let playsMedia = true
    let playbackVisibleAncestorID: String?
    private let player = GIFPlayerView()
    private let disposable = MetaDisposable()
    private var playable = false
    private var data: AVGifData?

    init(account: Account, message: Message, file: TelegramMediaFile) {
        playbackVisibleAncestorID = LoomMediaImages.key(message.id)
        let frame = CGRect(x: 0, y: 0, width: 30, height: 30)
        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        let scale = System.backingScale
        player.frame = frame
        if let videoLayer = player.layer {
            videoLayer.frame = frame
            layer.addSublayer(videoLayer)
        }
        player.layout()
        player.setSignal(chatMessagePhoto(account: account, imageReference: reference, scale: scale))
        player.set(arguments: TransformImageArguments(corners: ImageCorners(radius: 20), imageSize: frame.size, boundingSize: frame.size, intrinsicInsets: NSEdgeInsets()))
        let resource = account.postbox.mediaBox.resourceData(file.resource) |> deliverOnResourceQueue |> map { data in
            data.complete ? AVGifData.dataFrom(data.storagePath) : nil
        } |> deliverOnMainQueue
        disposable.set(resource.start(next: { [weak self] data in
            guard let self else { return }
            self.data = data
            self.updatePlayback()
        }))
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        updatePlayback()
    }

    private func updatePlayback() {
        player.set(data: playable ? data : nil)
    }

    deinit {
        disposable.dispose()
    }
}
