import Foundation
import FoundationUtils
import TelegramCore
import ObjcUtils
import Postbox
import SwiftSignalKit
import LoomCore
import LottiePlayer
import MediaDecodeXPC
import ImageDecodeXPC
import InAppSettings
import TelegramMediaResources
import TelegramContext
import TelegramUtils
import TelegramTheme
import ChatModeTypes
import TelegramMediaImages
import InputView

public enum Sender {
    private static func inspect(_ container: MediaSenderContainer, queue: Queue) -> Signal<(MediaDecodeMetadata?, LoomPixelImage?, PendingVideoRenderInfo?), NoError> {
        let path = container.path
        let mime = resolvedMIMEType(for: container)
        let pending = PendingVideoRenders.shared.info(for: path)
        let metadata = Signal<MediaDecodeMetadata?, NoError> { subscriber in
            let cancelled = Atomic(value: false)
            var busy = MediaDecodeBackoff(initial: 0.01, maximum: 0.16)
            func request() {
                guard !cancelled.with({ $0 }) else { return }
                MediaDecodeClient.shared.metadata(path: path) { result in
                    guard !cancelled.with({ $0 }) else { return }
                    if case .failure(.busy) = result {
                        queue.after(busy.next()) { request() }
                        return
                    }
                    subscriber.putNext(try? result.get())
                    subscriber.putCompletion()
                }
            }
            request()
            return ActionDisposable { _ = cancelled.swap(true) }
        }
        if mime.hasPrefix("audio/"), !(container is VoiceSenderContainer) {
            return metadata |> deliverOn(queue) |> map { ($0, $0?.artwork, pending) }
        }
        guard mime.hasPrefix("video") else { return .single((nil, nil, pending)) }
        if let frame = pending?.frame {
            let options = ImageDecodeOptions(maxPixelSize: 320, transform: false)
            return .single((nil, ImageDecodeClient.shared.decodeSynchronously(frame, options: options)?.image, pending))
        }
        let needsTracks = pending == nil && !container.isFile && !(container is VideoMessageSenderContainer)
        let thumbnail = isolatedMediaThumbnail(path: path, maximumSize: CGSize(width: 320, height: 320), webm: mime == "video/webm")
        return combineLatest(needsTracks ? metadata : .single(nil), thumbnail) |> deliverOn(queue) |> map { info, image in (info, image, pending) }
    }

    private static func previewForFile(_ path: String, thumbnail: LoomPixelImage? = nil, isSecretRelated: Bool, account: Account, colorQuality: Float = 0.7) -> [TelegramMediaImageRepresentation] {
        let mime = MIMEType(path)
        let image: LoomPixelImage?
        if mime.hasPrefix("image") || mime.hasSuffix("pdf") {
            image = isolatedImageData(contentsOf: URL(fileURLWithPath: path)).flatMap { isolatedCGImage(data: $0, maxPixelSize: 320) }
        } else {
            image = thumbnail
        }
        guard let image, let data = compressImageToJPEG(image, quality: mime.hasPrefix("video") ? 0.3 : colorQuality) else { return [] }
        let resource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: isSecretRelated)
        account.postbox.mediaBox.storeResourceData(resource.id, data: data)
        return [TelegramMediaImageRepresentation(dimensions: image.pixelSize.pixel, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
    }

    public static func enqueue(input:ChatTextInputState, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, disablePreview:Bool = false, linkBelowMessage: Bool = false, largeMedia: Bool? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, mediaPreview: TelegramMediaWebpage? = nil, emptyHandler:(()->Void)? = nil, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, ephemeralBotPeerId: PeerId? = nil, observedResult: ((Int, [MessageId?]) -> Void)? = nil) -> Signal<[MessageId?],NoError> {
        
        var inset:Int = 0
        let dynamicEmojiOrder = context.stickerSettings.dynamicPackOrder
        
        var input:ChatTextInputState = input
        
        let emojiText = input.inputText.fixed
        if input.attributes.isEmpty {
            input = ChatTextInputState(inputText: input.inputText.trimmed)
        }
        
        
        if FastSettings.isPossibleReplaceEmojies {
            let replacements = ChatHistoryModelHooks.shared.replaceEmojis(input.inputText, input.literalRanges)
            if !replacements.isEmpty {
                var replaced = replacements.reversed().reduce(input.textInputState()) { $0.replacingCharacters(in: $1.range.location ..< NSMaxRange($1.range), with: $1.emoji) }
                replaced.selectionRange = 0 ..< replaced.length
                input = replaced.textInputState()
            }
        }
        
        var mediaReference: AnyMediaReference? = nil
        
        
        let diceEmojis = ChatHistoryModelHooks.shared.interactiveDiceEmojis(context.appConfiguration)
        if diceEmojis.contains(input.inputText), peerId.namespace != Namespaces.Peer.SecretChat {
            mediaReference = AnyMediaReference.standalone(media: TelegramMediaDice(emoji: input.inputText, value: nil))
            input = ChatTextInputState(inputText: "")
        }
        
        if let media = mediaPreview, !disablePreview {
            mediaReference = AnyMediaReference.standalone(media: media)
        }
        
        
        
        
        
        

        let mapped = cut_long_message( input.inputText, 4096).compactMap { message -> EnqueueMessage? in
            let subState = input.subInputState(from: NSMakeRange(inset, message.length))
            inset += message.length
            

            var attributes:[MessageAttribute] = [textEntities(for: subState, peerId: peerId)]
            if let date = atDate {
                attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod))
            }
            if let attr = suggestPost?.attribute {
                attributes.append(attr)
            }
            if disablePreview {
                attributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))
            }
            if FastSettings.isChannelMessagesMuted(peerId) || silent {
                attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
            }
            if let sendAsPeerId = sendAsPeerId {
                attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
            }
            if let messageEffect {
                attributes.append(EffectMessageAttribute(id: messageEffect.id))
            }
            if let sendPaidMessageStars {
                attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
            }
            attributes.append(WebpagePreviewMessageAttribute(leadingPreview: !linkBelowMessage, forceLargeMedia: largeMedia, isManuallyAdded: false, isSafe: true))

            
           
            if !subState.inputText.isEmpty || mediaReference != nil {
                return .message(text: subState.inputText, attributes: attributes, inlineStickers: subState.inlineMedia, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? subState.upstairCollections : [])
            } else {
                return nil
            }
        }
        
        func observe(_ signal: Signal<[MessageId?], NoError>) -> Signal<[MessageId?], NoError> {
            guard let observedResult else { return signal }
            let expectedCount = mapped.count
            return signal |> map { ids in
                observedResult(expectedCount, ids)
                return ids
            }
        }

        if let customChatContents {
            return observe(customChatContents.enqueueMessages(messages: mapped))
        }
        guard !mapped.isEmpty else {
            DispatchQueue.main.async {
                emptyHandler?()
            }
            return .complete()
        }

        let inlineMedia = input.inlineMedia.map { $0.key }
        let allowsEphemeralBot = atDate == nil && suggestPost == nil && replyStoryId == nil
        let preparedMessages: Signal<[EnqueueMessage], NoError>
        if allowsEphemeralBot, let ephemeralBotPeerId {
            preparedMessages = .single(ephemeralBotCommand(botPeerId: ephemeralBotPeerId, text: input.inputText).apply(to: mapped))
        } else if allowsEphemeralBot, mayContainTypedEphemeralBotCommand(input.inputText) {
            let text = input.inputText
            preparedMessages = context.engine.peers.peerCommands(id: peerId) |> take(1) |> map { commands in
                return resolveEphemeralBotCommand(text: text, peerCommands: commands)?.apply(to: mapped) ?? mapped
            }
        } else {
            preparedMessages = .single(mapped)
        }
        return observe(preparedMessages |> mapToSignal { messages in
            return enqueueMessages(account: context.account, peerId: peerId, messages: messages)
        } |> mapToSignal { value in
            let emojis = emojiText.recentEmojiCandidates
            var saves: [Signal<Void, NoError>] = []
            if !emojis.isEmpty {
                saves.append(saveUsedEmoji(emojis, postbox: context.account.postbox))
            }
            if !inlineMedia.isEmpty {
                saves.append(saveAnimatedUsedEmoji(inlineMedia, postbox: context.account.postbox))
            }
            guard !saves.isEmpty else { return .single(value) }
            return combineLatest(saves) |> map { _ in value }
        } |> deliverOnMainQueue)
    }

    public static func enqueue(message:EnqueueMessage, context: any AccountContextProtocol, peerId:PeerId) ->Signal<[MessageId?],NoError> {
        return  enqueueMessages(account: context.account, peerId: peerId, messages: [message])
            |> deliverOnMainQueue
    }
    
    public static func generateMedia(for container:MediaSenderContainer, account: Account, isSecretRelated: Bool, isCollage: Bool = false, isUniquelyReferencedTemporaryFile: Bool = true, customPreview: String? = nil, runQueue: Queue? = resourcesQueue, preferredRandomId: Int64? = nil) -> Signal<(Media,String), NoError> {
        let inputs = deferred { inspect(container, queue: runQueue ?? Queue.concurrentDefaultQueue()) }
        let signal = inputs |> map { metadata, thumbnail, pending -> (Media, String) in
            let path = container.path
            let randomId = preferredRandomId ?? arc4random64()

            func previews(_ path: String) -> [TelegramMediaImageRepresentation] {
                return previewForFile(path, thumbnail: thumbnail, isSecretRelated: isSecretRelated, account: account)
            }

            func file(mimeType: String, resource: TelegramMediaResource, previews: [TelegramMediaImageRepresentation], attributes: [TelegramMediaFileAttribute], videoCover: TelegramMediaImage? = nil) -> TelegramMediaFile {
                return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil,
                                         resource: resource, previewRepresentations: previews, videoThumbnails: [], videoCover: videoCover,
                                         immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
            }

            func fileMedia(isMedia: Bool) -> TelegramMediaFile {
                let mimeType = resolvedMIMEType(for: container)
                let attributes = fileAttributes(for: mimeType, path: path, metadata: metadata, pending: pending, isMedia: isMedia)
                let resource: TelegramMediaResource
                if path.isDirectory {
                    resource = LocalFileArchiveMediaResource(randomId: randomId, path: path)
                } else if pending != nil {
                    resource = LocalFileVideoMediaResource(randomId: randomId, path: path)
                } else {
                    resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, size: fileSize(path))
                }
                return file(mimeType: mimeType, resource: resource, previews: previews(path), attributes: attributes)
            }

            func recordingResource(_ id: Int64?) -> TelegramMediaResource {
                if let id, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    let resource = LocalFileMediaResource(fileId: id, size: fileSize(path), isSecretRelated: isSecretRelated)
                    account.postbox.mediaBox.storeResourceData(resource.id, data: data)
                    return resource
                }
                return LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile, size: fileSize(path))
            }

            func photo(_ imageData: Data) -> TelegramMediaImage? {
                let dimension: CGFloat = FastSettings.photoDimension
                guard let image = isolatedCGImage(data: imageData, maxPixelSize: Int(dimension)) else { return nil }
                let size = image.pixelSize
                guard size.width / 10 <= size.height, size.height >= 40 else { return nil }
                let data = compressImageToJPEG(image, quality: 0.75)
                let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).jpeg"
                FileManager.default.createFile(atPath: path, contents: data)
                let scaledSize = size.fitted(CGSize(width: dimension, height: dimension))
                let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile)
                let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(scaledSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: randomId), representations: [representation],
                                          immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            }

            let media: Media
            if container.isFile {
                media = fileMedia(isMedia: false)
            } else {
                let mimeType = MIMEType(path)
                if let voice = container as? VoiceSenderContainer {
                    let resource = recordingResource(voice.id)
                    let attribute = TelegramMediaFileAttribute.Audio(isVoice: true, duration: Int(voice.data.duration), title: nil, performer: nil, waveform: voice.data.waveform)
                    media = file(mimeType: voiceMime, resource: resource, previews: [], attributes: [attribute])
                } else if let video = container as? VideoMessageSenderContainer {
                    let resource = recordingResource(video.id)
                    let side = Int32(exactly: video.size.width * 10) ?? 0, inset = side / 12
                    let rect = TelegramMediaVideoDisplayMetadata.Rect(x: inset, y: inset, w: side - 2 * inset, h: side - 2 * inset)
                    let metadata: TelegramMediaVideoDisplayMetadata? = video.shape == .circle || side < 12 ? nil : .init(events: [
                        .init(pts: 0, isInstant: true, data: .trackMap(primary: rect, secondary: nil)),
                        .init(pts: 0, isInstant: true, data: .shape(video.shape))
                    ])
                    let attribute = TelegramMediaFileAttribute.Video(duration: Double(video.duration), size: PixelDimensions(video.size), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: metadata)
                    media = file(mimeType: mimeType, resource: resource, previews: previews(path), attributes: [attribute])
                } else if mimeType.hasPrefix("image/webp") {
                    let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, isUniquelyReferencedTemporaryFile: false, size: fileSize(path))
                    media = file(mimeType: mimeType, resource: resource, previews: previews(path), attributes: fileAttributes(for: mimeType, path: path, metadata: metadata, pending: pending, isMedia: true))
                } else if mimeType.hasPrefix("image/"), !mimeType.hasSuffix("gif"), let imageData = isolatedImageData(contentsOf: URL(fileURLWithPath: path)) {
                    if let image = photo(imageData) {
                        media = image
                    } else {
                        media = fileMedia(isMedia: true)
                    }
                } else if mimeType.hasPrefix("video") || mimeType.hasPrefix("image/gif") {
                    let attributes = fileAttributes(for: mimeType, path: path, metadata: metadata, pending: pending, isMedia: true, inCollage: isCollage)
                    let resource: TelegramMediaResource
                    let videoCover: TelegramMediaImage?
                    if mimeType.hasPrefix("video") {
                        videoCover = customPreview.map { preview in
                            let representations = previewForFile(preview, isSecretRelated: isSecretRelated, account: account, colorQuality: 1)
                            return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        }
                        resource = LocalFileVideoMediaResource(randomId: randomId, path: path)
                    } else {
                        videoCover = nil
                        resource = LocalFileGifMediaResource(randomId: randomId, path: path)
                    }
                    media = file(mimeType: "video/mp4", resource: resource, previews: previews(path), attributes: attributes, videoCover: videoCover)
                } else {
                    media = fileMedia(isMedia: true)
                }
            }
            return (media, container.caption)
        }
        return runQueue.map { signal |> runOn($0) } ?? signal
    }

    static func fileAttributes(for mime: String, path: String, metadata: MediaDecodeMetadata?, pending: PendingVideoRenderInfo?, isMedia: Bool, inCollage: Bool = false) -> [TelegramMediaFileAttribute] {
        var attrs: [TelegramMediaFileAttribute] = []
        if mime.hasPrefix("audio/") {
            let parts = path.nsstring.lastPathComponent.components(separatedBy: "-")
            let title: String, performer: String
            if let song = metadata?.title, !song.isEmpty, let artist = metadata?.performer, !artist.isEmpty {
                (title, performer) = (song, artist)
            } else {
                (title, performer) = parts.count == 2 ? (parts[0], parts[1]) : ("Untitled", "Unknown Artist")
            }
            attrs.append(.Audio(isVoice: false, duration: Int(metadata?.duration ?? 0), title: title, performer: performer, waveform: nil))
        }
        func videoFileName() -> TelegramMediaFileAttribute {
            return .FileName(fileName: path.nsstring.lastPathComponent.nsstring.deletingPathExtension.appending(".mp4"))
        }

        if mime.hasPrefix("video"), isMedia {
            if let pending {
                attrs.append(.Video(duration: pending.duration, size: PixelDimensions(pending.dimensions), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil))
                attrs.append(videoFileName())
                if !inCollage, !pending.hasAudio { attrs.append(.Animated) }
                return attrs
            }
            if let metadata, metadata.hasVideo {
                attrs.append(.Video(duration: metadata.duration, size: PixelDimensions(metadata.videoSize), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil))
                attrs.append(videoFileName())
                if !mime.hasSuffix("mp4") { attrs.append(.hintFileIsLarge) }
                if !inCollage, !metadata.hasAudio, !EditedPhotoVideos.shared.contains(path: path) { attrs.append(.Animated) }
                return attrs
            }
        }

        if mime.hasSuffix("gif"), isMedia {
            let size = isolatedImageData(contentsOf: URL(fileURLWithPath: path)).flatMap {
                ImageDecodeClient.shared.decodeSynchronously($0, options: ImageDecodeOptions(probeOnly: true))?.originalSize
            } ?? .zero
            attrs.append(TelegramMediaFileAttribute.Video(duration: 0, size: size.pixel, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
            if !inCollage {
                attrs.append(TelegramMediaFileAttribute.Animated)
            }
            attrs.append(videoFileName())

        } else if mime.hasPrefix("image"), !mime.hasPrefix("image/webp"),
                  let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path)),
                  let decoded = ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(probeOnly: true)) {
            let size = decoded.orientation >= 5 ? NSSize(width: decoded.originalSize.height, height: decoded.originalSize.width) : decoded.originalSize
            attrs.append(TelegramMediaFileAttribute.ImageSize(size: size.pixel))
            attrs.append(TelegramMediaFileAttribute.FileName(fileName: path.nsstring.lastPathComponent))
            
        } else if mime.hasPrefix("image/webp") {
            var size: NSSize = NSMakeSize(512, 512)
            if let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path)) {
                size = ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(probeOnly: true, format: .webP))?.originalSize ?? size
            }
            
            attrs.append(TelegramMediaFileAttribute.ImageSize(size: size.pixel))
            attrs.append(TelegramMediaFileAttribute.FileName(fileName: path.nsstring.lastPathComponent))
            attrs.append(.Sticker(displayText: "", packReference: nil, maskData: nil))

        } else {
            let fileName = path.nsstring.lastPathComponent
            var displayName = fileName.contains("tg_temp_archive_") ? "Telegram Archive" : fileName
            if path.isDirectory {
                displayName += ".zip"
            }
            attrs.append(.FileName(fileName: displayName))
        }
        return attrs
    }
    
    public static func forwardMessages(messageIds:[MessageId], context: any AccountContextProtocol, peerId:PeerId, replyId _: EngineMessageReplySubject?, threadId: Int64?, hideNames: Bool = false, hideCaptions: Bool = false, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, sendPaidMessageStars: StarsAmount? = nil) -> Signal<[MessageId?], NoError> {
        
        var fwdMessages:[EnqueueMessage] = []
        
        let sorted = messageIds.sorted(by: >)
        
        var attributes: [MessageAttribute] = []        
        if FastSettings.isChannelMessagesMuted(peerId) || silent {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if hideNames || hideCaptions {
            attributes.append(ForwardOptionsMessageAttribute(hideNames: hideNames || hideCaptions, hideCaptions: hideCaptions))
        }
        
        if let sendPaidMessageStars {
            attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
        }
        
        if let date = atDate {
            attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod))
        }
        if let sendAsPeerId = sendAsPeerId {
            attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
        }
        
        let threadId: Int64? = threadId

        for msgId in sorted {
            fwdMessages.append(EnqueueMessage.forward(source: msgId, threadId: threadId, grouping: messageIds.count > 1 ? .auto : .none, attributes: attributes, correlationId: nil))
        }
        return enqueueMessages(account: context.account, peerId: peerId, messages: fwdMessages.reversed())
    }
    
    public static func shareContact(context: any AccountContextProtocol, peerId:PeerId, media:Media, replyId: EngineMessageReplySubject?, threadId: Int64?, sendAsPeerId: PeerId? = nil, sendPaidMessageStars: StarsAmount? = nil) -> Signal<[MessageId?], NoError>  {
        
        var attributes:[MessageAttribute] = []
        if FastSettings.isChannelMessagesMuted(peerId) {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if let sendAsPeerId = sendAsPeerId {
            attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
        }
        
        if let sendPaidMessageStars {
            attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
        }
        return enqueueMessages(account: context.account, peerId: peerId, messages: [EnqueueMessage.message(text: "", attributes: attributes, inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
    }
    
    public static func enqueue(media:[MediaSenderContainer], context: any AccountContextProtocol, peerId:PeerId, replyId: EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId:PeerId? = nil, query: String? = nil, isSpoiler: Bool = false, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, leadingText: Bool = false, sendPaidMessageStars: StarsAmount? = nil) ->Signal<[MessageId?], NoError> {
        let messages = media.map { path -> Signal<EnqueueMessage, NoError> in
            var attributes: [MessageAttribute] = []
            appendMediaRoutingAttributes(to: &attributes, peerId: peerId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: sendAsPeerId, query: query, paidStars: sendPaidMessageStars)
            
            if isSpoiler {
                attributes.append(MediaSpoilerMessageAttribute())
            }
            
            if leadingText {
                attributes.append(InvertMediaMessageAttribute())
            }

            
            if path.isOneTime {
                attributes.append(AutoremoveTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: 0))
            }
            
            if let messageEffect {
                attributes.append(EffectMessageAttribute(id: messageEffect.id))
            }
            
            return generateMedia(for: path, account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> map { media, caption in
                EnqueueMessage.message(text: caption, attributes: attributes, inlineStickers: [:], mediaReference: .standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            }
        }

        return combineLatest(messages) |> mapToSignal { prepared in
            combineLatest(prepared.map { message in
                if let customChatContents { return customChatContents.enqueueMessages(messages: [message]) }
                return enqueueMessages(account: context.account, peerId: peerId, messages: [message])
            })
        } |> deliverOnMainQueue |> map { $0.flatMap { $0 } } |> take(1)
    }

    public static func enqueue(media:Media, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, query: String? = nil, collectionId: ItemCollectionId? = nil, customChatContents: ChatCustomContentsProtocol? = nil, sendPaidMessageStars: StarsAmount? = nil, observedResult: ((Int, [MessageId?]) -> Void)? = nil) ->Signal<[MessageId?],NoError> {
        return enqueue(media: [media], caption: ChatTextInputState(), context: context, peerId: peerId, replyId: replyId, threadId: threadId, replyStoryId: replyStoryId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, collectionId: collectionId, customChatContents: customChatContents, sendPaidMessageStars: sendPaidMessageStars, observedResult: observedResult)
    }

    public static func canHaveSpoiler(_ media: Media) -> Bool {
        if media is TelegramMediaImage {
            return true
        }
        if let file = media as? TelegramMediaFile {
            return file.isVideo && !file.isInstantVideo && !file.isSticker && !file.isAnimatedSticker
        }
        return false
    }

    public static func enqueue(media:[Media], caption: ChatTextInputState, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, isCollage: Bool = false, additionText: ChatTextInputState? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, query: String? = nil, collectionId: ItemCollectionId? = nil, isSpoiler: Bool = false, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, leadingText: Bool = false, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, spoilerIndices: Set<Int> = [], observedResult: ((Int, [MessageId?]) -> Void)? = nil) ->Signal<[MessageId?],NoError> {
        
        let dynamicEmojiOrder: Bool = context.stickerSettings.dynamicPackOrder
        
        
        var attributes:[MessageAttribute] = [textEntities(for: caption, peerId: peerId)]
        let caption = Atomic(value: caption)
        appendMediaRoutingAttributes(to: &attributes, peerId: peerId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: sendAsPeerId, query: query, paidStars: sendPaidMessageStars)
        if isSpoiler {
            attributes.append(MediaSpoilerMessageAttribute())
        }
        if let messageEffect {
            attributes.append(EffectMessageAttribute(id: messageEffect.id))
        }
        if let attr = suggestPost?.attribute {
            attributes.append(attr)
        }
        if leadingText {
            attributes.append(InvertMediaMessageAttribute())
        }
                
        let localGroupingKey = isCollage ? arc4random64() : nil
        
        var upCollections:[ItemCollectionId] = []
        if let collectionId = collectionId, dynamicEmojiOrder {
            upCollections.append(collectionId)
        }
        
        var messages: [EnqueueMessage] = []
        let count = media.count
        let inlineMdeia = caption.with { $0.inlineMedia }
        for (i, media) in media.enumerated() {
            let text = media.isInteractiveMedia || i == count - 1 ? caption.swap(.init()).inputText : ""
            var messageAttributes = attributes
            if !isSpoiler, spoilerIndices.contains(i), canHaveSpoiler(media) {
                messageAttributes.append(MediaSpoilerMessageAttribute())
            }
            messages.append(EnqueueMessage.message(text: text, attributes: messageAttributes, inlineStickers: inlineMdeia, mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: localGroupingKey, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? upCollections : []))
        }
        
        if let input = additionText {
            var inset:Int = 0
            var input:ChatTextInputState = input
            
            if input.attributes.isEmpty {
                input = ChatTextInputState(inputText: input.inputText.trimmed)
            }
            let mapped = cut_long_message( input.inputText, 4096).map { message -> EnqueueMessage in
                let subState = input.subInputState(from: NSMakeRange(inset, message.length))
                inset += message.length

                var attributes:[MessageAttribute] = [textEntities(for: subState, peerId: peerId)]

                appendMediaRoutingAttributes(to: &attributes, peerId: peerId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: sendAsPeerId, paidStars: sendPaidMessageStars)
                
                return EnqueueMessage.message(text: subState.inputText, attributes: attributes, inlineStickers: subState.inlineMedia, mediaReference: nil, threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? subState.upstairCollections : [])
            }
            messages.insert(contentsOf: mapped, at: 0)
        }
        let expectedCount = messages.count
        let signal: Signal<[MessageId?], NoError>
        if let customChatContents {
            signal = customChatContents.enqueueMessages(messages: messages)
        } else {
            signal = enqueueMessages(account: context.account, peerId: peerId, messages: messages)
        }
        return signal |> deliverOnMainQueue |> take(1) |> map { ids in
            observedResult?(expectedCount, ids)
            return ids
        }
    }

    private static func textEntities(for state: ChatTextInputState, peerId: PeerId) -> TextEntitiesMessageAttribute {
        let parsing: [MessageTextEntityType] = peerId.namespace == Namespaces.Peer.SecretChat ? [.Url, .Hashtag] : [.Hashtag]
        return TextEntitiesMessageAttribute(entities: state.messageTextEntities(parsing, extractDates: peerId.namespace == Namespaces.Peer.CloudUser))
    }

    private static func appendMediaRoutingAttributes(to attributes: inout [MessageAttribute], peerId: PeerId, silent: Bool, atDate: Date?, repeatPeriod: Int32?, sendAsPeerId: PeerId?, query: String? = nil, paidStars: StarsAmount?) {
        if FastSettings.isChannelMessagesMuted(peerId) || silent {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if let atDate {
            attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(atDate.timeIntervalSince1970), repeatPeriod: repeatPeriod))
        }
        if let sendAsPeerId {
            attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
        }
        if let query, !query.isEmpty {
            attributes.append(EmojiSearchQueryMessageAttribute(query: query))
        }
        if let paidStars {
            attributes.append(PaidStarsMessageAttribute(stars: paidStars, postponeSending: false))
        }
    }
}
