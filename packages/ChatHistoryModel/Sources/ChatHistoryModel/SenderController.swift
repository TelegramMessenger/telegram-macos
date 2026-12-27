import Foundation; import LoomCore
import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import PlatformServices
import ImageDecodeXPC
import InAppSettings
import MediaDecodeXPC
import TelegramMediaResources
import TelegramContext
import TelegramHelpers
import TelegramUtils
import TelegramTheme
import ChatModeTypes
import TelegramMediaImages
import ChatInputText
#if canImport(PlatformMac)
import PlatformMac
#endif

public enum Sender {
    private static func previewForFile(_ path: String, isSecretRelated: Bool, account: Account, colorQuality: Float? = nil) -> [TelegramMediaImageRepresentation] {
        let mimeType = MIMEType(path)
        let isVideo = mimeType.hasPrefix("video")
        let image: LoomPixelImage?
        let destinationQuality: Float
        let destinationSize: Int
        if isVideo {
            destinationQuality = 0.3
            destinationSize = 320
            if let frame = PendingVideoRenders.shared.info(for: path)?.frame {
                image = ImageDecodeClient.shared.decodeSynchronously(frame, options: ImageDecodeOptions(maxPixelSize: 320, transform: false))?.image
            } else {
                image = MediaDecodeFiles.current.firstFrame(path: path, maximumSize: CGSize(width: 320, height: 320))?.cgImage
            }
        } else if mimeType.hasPrefix("audio/") {
            destinationQuality = colorQuality ?? 0.7
            destinationSize = 320
            image = MediaDecodeFiles.current.artwork(path: path).flatMap(filePreviewThumbnail)
        } else if (mimeType.hasPrefix("image") || mimeType.hasSuffix("pdf") && !mimeType.hasPrefix("image/webp")),
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            destinationQuality = colorQuality ?? 0.7
            destinationSize = colorQuality == nil ? 320 : 640
            image = filePreviewThumbnail(data)
        } else {
            return []
        }
        guard let image else { return [] }
        guard let data = Platform.current.jpegData(image, quality: Double(destinationQuality), maximumPixelSize: destinationSize) else {
            return []
        }
        let resource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: isSecretRelated)
        account.postbox.mediaBox.storeResourceData(resource.id, data: data)
        let dimensions = isVideo ? PixelDimensions(image.size) : image.size.pixel
        return [TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
    }
    private static func filePreviewThumbnail(_ data: Data) -> LoomPixelImage? {
        return ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(maxPixelSize: 320))?.image
    }

    private static func preparedText(_ state: ChatTextInputState) -> ChatTextInputState {
        let input = state.attributes.isEmpty ? ChatTextInputState(inputText: state.inputText.trimmed) : state
        guard FastSettings.isPossibleReplaceEmojies else { return input }
        let replacements = input.inputText.emojiShortcutReplacements(skipping: input.literalRanges)
        guard !replacements.isEmpty else { return input }
        var replaced = replacements.reversed().reduce(input.textInputState()) { $0.replacingCharacters(in: $1.range.location ..< NSMaxRange($1.range), with: $1.emoji) }
        replaced.selectionRange = 0 ..< replaced.length
        return replaced.textInputState()
    }

    public static func textMessageCount(_ state: ChatTextInputState) -> Int {
        let text = preparedText(state).inputText
        return text.isEmpty ? 0 : cut_long_message(text, 4096).count
    }

    public static func enqueue(input:ChatTextInputState, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, disablePreview:Bool = false, linkBelowMessage: Bool = false, largeMedia: Bool? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, mediaPreview: TelegramMediaWebpage? = nil, emptyHandler:(()->Void)? = nil, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, ephemeralBotPeerId: PeerId? = nil, observedResult: ((Int, [MessageId?]) -> Void)? = nil) -> Signal<[MessageId?],NoError> {
        var inset = 0
        let dynamicEmojiOrder = context.stickerSettings.dynamicPackOrder
        let emojiText = input.inputText.fixed
        var input = preparedText(input)
        var mediaReference: AnyMediaReference? = nil
        
        
        if context.appConfiguration.diceEmojis?.contains(input.inputText) == true, peerId.namespace != Namespaces.Peer.SecretChat {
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
    
    public struct PreparedImage {
        fileprivate let data: Data, dimensions: PixelDimensions, asFile: Bool

        fileprivate init?(_ bytes: Data, limit dimension: CGFloat = FastSettings.photoDimension) {
            guard let decoded = ImageDecodeClient.shared.decodeSynchronously(bytes, options: ImageDecodeOptions(maxPixelSize: Int(dimension))),
                  let image = decoded.image else { return nil }
            let size = image.size
            asFile = Self.needsFile(size)
            if asFile {
                guard decoded.typeIdentifier == "public.png" else { return nil }
                data = bytes
                dimensions = PixelDimensions(decoded.originalSize)
            } else {
                guard let jpeg = compressImageToJPEG(image, quality: 0.75) else { return nil }
                data = jpeg
                dimensions = PixelDimensions(size.fitted(CGSize(width: dimension, height: dimension)))
            }
        }

        private static func needsFile(_ size: CGSize) -> Bool { size.width / 10 > size.height || size.height < 40 }

        private static func png(_ resource: LocalFileMediaResource, _ dimensions: PixelDimensions) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: resource.fileId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: resource.size, attributes: [.FileName(fileName: "image.png"), .ImageSize(size: dimensions)], alternativeRepresentations: [])
        }

        public static func attachment(for preview: LoomPixelImage?) -> Media {
            if let preview, needsFile(preview.size) { return png(LocalFileMediaResource(fileId: 0), PixelDimensions(preview.size)) }
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }

        fileprivate func photo(_ resource: TelegramMediaResource, id: Int64) -> TelegramMediaImage {
            let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }

        public func store(in engine: TelegramEngine) -> Media {
            let resource = LocalFileMediaResource(fileId: arc4random64(), size: Int64(data.count))
            engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
            if asFile { return Self.png(resource, dimensions) }
            return photo(resource, id: resource.fileId)
        }
    }

    public static func prepareImage(_ data: Data) -> Signal<PreparedImage?, NoError> {
        deferred { .single(PreparedImage(data)) } |> runOn(resourcesQueue)
    }

    public static func generateMedia(for container:MediaSenderContainer, account: Account, isSecretRelated: Bool, isCollage: Bool = false, isUniquelyReferencedTemporaryFile: Bool = true, customPreview: String? = nil, photoLimit: CGFloat = FastSettings.photoDimension, runQueue: Queue? = resourcesQueue, preferredRandomId: Int64? = nil) -> Signal<(Media,String), NoError> {
        let signal = Signal<(Media, String), NoError> { subscriber in
            let path = container.path
            let source = Platform.current.regularFiles.isLink(path) ? URL(fileURLWithPath: path).followingLinks.path : path
            let randomId = preferredRandomId ?? arc4random64()

            func previews(_ path: String) -> [TelegramMediaImageRepresentation] {
                return previewForFile(path, isSecretRelated: isSecretRelated, account: account)
            }

            func file(mimeType: String, resource: TelegramMediaResource, previews: [TelegramMediaImageRepresentation], attributes: [TelegramMediaFileAttribute], videoCover: TelegramMediaImage? = nil) -> TelegramMediaFile {
                return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil,
                                         resource: resource, previewRepresentations: previews, videoThumbnails: [], videoCover: videoCover,
                                         immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
            }

            func fileMedia(isMedia: Bool) -> TelegramMediaFile {
                let mimeType = resolvedMIMEType(for: container)
                let attributes = fileAttributes(for: mimeType, path: path, isMedia: isMedia)
                let resource: TelegramMediaResource
                if path.isDirectory {
                    resource = LocalFileArchiveMediaResource(randomId: randomId, path: path)
                } else if PendingVideoRenders.shared.info(for: path) != nil {
                    resource = LocalFileVideoMediaResource(randomId: randomId, path: path)
                } else {
                    resource = LocalFileReferenceMediaResource(localFilePath: source, randomId: randomId, size: fileSize(source))
                }
                return file(mimeType: mimeType, resource: resource, previews: previews(path), attributes: attributes)
            }

            func recordingResource(_ id: Int64?) -> TelegramMediaResource {
                if let id, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    let resource = LocalFileMediaResource(fileId: container.isOneTime ? randomId : id, size: fileSize(path), isSecretRelated: isSecretRelated)
                    account.postbox.mediaBox.storeResourceData(resource.id, data: data)
                    return resource
                }
                return LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile, size: fileSize(path))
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
                    let resource = LocalFileReferenceMediaResource(localFilePath: source, randomId: randomId, isUniquelyReferencedTemporaryFile: false, size: fileSize(source))
                    media = file(mimeType: mimeType, resource: resource, previews: previews(path), attributes: fileAttributes(for: mimeType, path: path, isMedia: true))
                } else if mimeType.hasPrefix("image/"), !mimeType.hasSuffix("gif"), let imageData = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("tg_image_\(UUID().uuidString).jpeg")
                    if let image = PreparedImage(imageData, limit: photoLimit), !image.asFile, FileManager.default.createFile(atPath: temporary.path, contents: image.data) {
                        let resource = LocalFileReferenceMediaResource(localFilePath: temporary.path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile)
                        media = image.photo(resource, id: randomId)
                    } else {
                        media = fileMedia(isMedia: true)
                    }
                } else if MediaFileKinds.isSentAsFilm(mimeType: mimeType) || mimeType.hasPrefix("image/gif") {
                    let attributes = fileAttributes(for: mimeType, path: path, isMedia: true, inCollage: isCollage)
                    let resource: TelegramMediaResource
                    let videoCover: TelegramMediaImage?
                    if mimeType.hasPrefix("video") {
                        videoCover = customPreview.map { preview in
                            let representations = previewForFile(preview, isSecretRelated: isSecretRelated, account: account, colorQuality: 1)
                            return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        }
                        resource = LocalFileVideoMediaResource(randomId: randomId, path: source)
                    } else {
                        videoCover = nil
                        resource = LocalFileGifMediaResource(randomId: randomId, path: path)
                    }
                    media = file(mimeType: "video/mp4", resource: resource, previews: previews(path), attributes: attributes, videoCover: videoCover)
                } else {
                    media = fileMedia(isMedia: !mimeType.hasPrefix("video"))
                }
            }
            subscriber.putNext((media, container.caption))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        return runQueue.map { signal |> runOn($0) } ?? signal
    }

    public static func fileAttributes(for mime:String, path:String, isMedia:Bool = false, inCollage: Bool = false) -> [TelegramMediaFileAttribute] {
        var attrs:[TelegramMediaFileAttribute] = []
        
        if mime.hasPrefix("audio/") {
            let audio = MediaDecodeFiles.current.audio(path: path)
            attrs.append(.Audio(isVoice: false, duration: Int(audio.duration), title: audio.title, performer: audio.performer, waveform: nil))
        }
        func videoFileName() -> TelegramMediaFileAttribute {
            return .FileName(fileName: path.nsstring.lastPathComponent.nsstring.deletingPathExtension.appending(".mp4"))
        }

        if mime.hasPrefix("video"), isMedia {
            if let pending = PendingVideoRenders.shared.info(for: path) {
                attrs.append(.Video(duration: pending.duration, size: PixelDimensions(pending.dimensions), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil))
                attrs.append(videoFileName())
                if !inCollage, !pending.hasAudio {
                    attrs.append(.Animated)
                }
                return attrs
            }
            let isEditedPhoto = EditedPhotoVideos.shared.contains(path: path)
            if let video = MediaDecodeFiles.current.video(path: path) {
                attrs.append(.Video(duration: video.duration, size: PixelDimensions(video.size), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil))
                attrs.append(videoFileName())
                if !mime.hasSuffix("mp4") {
                    attrs.append(.hintFileIsLarge)
                }
                if !inCollage, !video.hasAudio, !isEditedPhoto {
                    attrs.append(.Animated)
                }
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
    
    public static func forwardMessages(messageIds:[MessageId], context: any AccountContextProtocol, peerId:PeerId, threadId: Int64?, hideNames: Bool = false, hideCaptions: Bool = false, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, sendPaidMessageStars: StarsAmount? = nil) -> Signal<[MessageId?], NoError> {
        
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
        var senders:[Signal<[MessageId?], NoError>] = []
        
        
       
        
        for path in media {
            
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
            
            senders.append(generateMedia(for: path, account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> mapToSignal { media, caption -> Signal< [MessageId?], NoError> in
                let message = EnqueueMessage.message(text: caption, attributes:attributes, inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                if let customChatContents  {
                    return customChatContents.enqueueMessages(messages: [message])
                } else {
                    return enqueueMessages(account: context.account, peerId: peerId, messages: [message])
                }
            })
        }
        
        return combineLatest(senders) |> deliverOnMainQueue |> map { $0.flatMap { $0 } } |> take(1)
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
                
        let groupingKeys = isCollage ? media.albums.flatMap { [Int64?](repeating: arc4random64(), count: $0.count) } : media.map { _ in nil }
        
        var upCollections:[ItemCollectionId] = []
        if let collectionId = collectionId, dynamicEmojiOrder {
            upCollections.append(collectionId)
        }
        
        var messages: [EnqueueMessage] = []
        let pictures = media.map(\.isInteractiveMedia)
        let inlineMdeia = caption.with { $0.inlineMedia }
        for (i, media) in media.enumerated() {
            let text = pictures[i] || i == pictures.count - 1 ? caption.swap(.init()).inputText : ""
            var messageAttributes = attributes
            if !isSpoiler, spoilerIndices.contains(i), canHaveSpoiler(media) {
                messageAttributes.append(MediaSpoilerMessageAttribute())
            }
            messages.append(EnqueueMessage.message(text: text, attributes: messageAttributes, inlineStickers: inlineMdeia, mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: groupingKeys[i], correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? upCollections : []))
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
