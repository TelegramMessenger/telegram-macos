import Foundation; import LoomApp
import FoundationUtils
import TelegramCore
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
    static func previewData(for mime: String, path: String) -> Data? {
        guard mime.hasPrefix("image") || mime.hasSuffix("pdf") else { return nil }
        return isolatedImageData(contentsOf: URL(fileURLWithPath: path))
    }

    private static func previewForFile(_ path: String, isSecretRelated: Bool, account: Account, isCover: Bool = false) -> [TelegramMediaImageRepresentation] {
        let mime = MIMEType(path)
        let isVideo = mime.hasPrefix("video"), isAudio = mime.hasPrefix("audio/")
        let image: LoomPixelImage?
        if isVideo {
            if let frame = PendingVideoRenders.shared.info(for: path)?.frame {
                image = ImageDecodeClient.shared.decodeSynchronously(frame, options: ImageDecodeOptions(maxPixelSize: 320, transform: false))?.image
            } else {
                image = MediaDecodeFiles.current.firstFrame(path: path, maximumSize: CGSize(width: 320, height: 320))?.cgImage
            }
        } else {
            let bytes = isAudio ? MediaDecodeFiles.current.artwork(path: path) : previewData(for: mime, path: path)
            guard let bytes else { return [] }
            image = ImageDecodeClient.shared.decodeSynchronously(bytes, options: ImageDecodeOptions(maxPixelSize: 320))?.image
        }
        let quality: Float = isVideo ? 0.3 : isCover ? 1 : 0.7
        let maximum = isCover && !isVideo && !isAudio ? 640 : 320
        guard let image, let data = Platform.current.jpegData(image, quality: Double(quality), maximumPixelSize: maximum) else { return [] }
        let resource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: isSecretRelated)
        TelegramEngine(account: account).resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
        let dimensions = isVideo ? PixelDimensions(image.size) : image.size.pixel
        return [TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
    }

    private static func preparedText(_ state: ChatTextInputState) -> ChatTextInputState {
        guard DeviceSettings.isPossibleReplaceEmojies else {
            return state.attributes.isEmpty ? ChatTextInputState(inputText: state.inputText.trimmed) : state
        }
        return state.expandingEmojiShortcuts(handle: emojiShortcutsHandle)
    }

    public static func textMessageCount(_ state: ChatTextInputState) -> Int {
        let input = preparedText(state)
        if input.inputText.utf16.count <= 4096 { return input.inputText.isEmpty ? 0 : 1 }
        return input.splitParts(limit: 4096).lazy.filter { !$0.inputText.isEmpty }.count
    }

    public static func enqueue(input:ChatTextInputState, context: any AccountContextProtocol, peerId:EnginePeer.Id, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: EngineStoryId? = nil, disablePreview:Bool = false, linkBelowMessage: Bool = false, largeMedia: Bool? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, mediaPreview: TelegramMediaWebpage? = nil, emptyHandler:(()->Void)? = nil, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, ephemeralBotPeerId: EnginePeer.Id? = nil, observedResult: ((Int, [EngineMessage.Id?]) -> Void)? = nil) -> Signal<[EngineMessage.Id?],NoError> {
        let dynamicEmojiOrder = context.stickerSettings.dynamicPackOrder
        let emojiText = input.inputText.fixed
        var input = preparedText(input)
        var mediaReference: AnyMediaReference? = nil
        if context.appConfiguration.diceEmojis?.contains(input.inputText) == true, peerId.namespace != Namespaces.Peer.SecretChat {
            mediaReference = AnyMediaReference.standalone(media: TelegramMediaDice(emoji: input.inputText, value: nil))
            input = ChatTextInputState(inputText: "")
        }
        if let media = mediaPreview, !disablePreview { mediaReference = AnyMediaReference.standalone(media: media) }

        let parts = input.splitParts(limit: 4096), linked = parts.firstIndex { $0.messageTextEntities([.Url]).contains { if case .TextUrl = $0.type { true } else { $0.type == .Url } } } ?? 0
        let mapped = parts.enumerated().compactMap { index, subState -> EnqueueMessage? in
            let mediaReference = index == linked ? mediaReference : nil
            guard !subState.inputText.isEmpty || mediaReference != nil else { return nil }
            var attributes: [EngineMessage.Attribute] = [textEntities(for: subState, peerId: peerId)] + deliveryAttributes(peerId, account: context.account.id.int64, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, effect: messageEffect, suggestPost: suggestPost, paidStars: sendPaidMessageStars)
            if disablePreview { attributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews])) }
            attributes.append(WebpagePreviewMessageAttribute(leadingPreview: !linkBelowMessage, forceLargeMedia: largeMedia, isManuallyAdded: false, isSafe: true))
            return .message(text: subState.inputText, attributes: attributes, inlineStickers: subState.inlineMedia, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? subState.upstairCollections : [])
        }

        func observe(_ signal: Signal<[EngineMessage.Id?], NoError>) -> Signal<[EngineMessage.Id?], NoError> {
            signal |> beforeNext { observedResult?(mapped.count, $0) }
        }

        if let customChatContents { return observe(customChatContents.enqueueMessages(messages: mapped)) }
        guard !mapped.isEmpty else {
            DispatchQueue.main.async { emptyHandler?() }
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
            return enqueue(messages: messages, context: context, peerId: peerId)
        } |> mapToSignal { value in
            let emojis = emojiText.recentEmojiCandidates
            var saves: [Signal<Void, NoError>] = []
            if !emojis.isEmpty { saves.append(saveUsedEmoji(emojis, engine: context.engine)) }
            if !inlineMedia.isEmpty { saves.append(saveAnimatedUsedEmoji(inlineMedia, engine: context.engine)) }
            guard !saves.isEmpty else { return .single(value) }
            return combineLatest(saves) |> map { _ in value }
        } |> deliverOnMainQueue)
    }

    public static func enqueue(messages: [EnqueueMessage], context: any AccountContextProtocol, peerId: EnginePeer.Id, customChatContents: ChatCustomContentsProtocol? = nil) -> Signal<[EngineMessage.Id?], NoError> {
        let removeFilms: ([EngineMessage.Id?]) -> Void = { ids in
            for case let (.message(_, _, _, reference, _, _, _, _, _, _), _?) in zip(messages, ids) {
                ((reference?.media as? TelegramMediaFile)?.resource as? LocalFileVideoMediaResource)?.removeFile { context.engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id($0.id)) != nil }
            }
        }
        let files = messages.compactMap { message -> (TelegramMediaFile, LocalFileArchiveMediaResource)? in
            guard case let .message(_, _, _, reference?, _, _, _, _, _, _) = message,
                  let file = reference.media as? TelegramMediaFile, let archive = file.resource as? LocalFileArchiveMediaResource,
                  archive.isStagingDirectory else { return nil }
            return (file, archive)
        }
        func enqueue() -> Signal<[EngineMessage.Id?], NoError> {
            if let customChatContents {
                let ids = customChatContents.enqueueMessages(messages: messages)
                return customChatContents.kind.isLocalConversation ? ids : ids |> beforeNext(removeFilms)
            }
            return Signal<Void, NoError>.single(()) |> deliverOnMainQueue |> mapToSignal {
                PendingChatRemovals.get(context).clearBeforeSending(to: peerId)
                return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)) |> map { ($0 as? CachedChannelData)?.sendAsPeerId.map { [SendAsMessageAttribute(peerId: $0)] } ?? [] }
            } |> mapToSignal { sendAs in enqueueMessages(account: context.account, peerId: peerId, messages: messages.map { $0.withUpdatedAttributes { $0 + sendAs } }) } |> beforeNext(removeFilms)
        }
        guard !files.isEmpty else { return enqueue() }
        let engine = context.engine, owner = ArchiveTicket.owner(context.account)
        return context.sharedContext.accountManager.accessChallengeData() |> take(1) |> deliverOnMainQueue |> mapToSignal { access in
            let protect = access.data.isLockable || context.sharedContext.lockState.isPasscodeLocked || customChatContents != nil
            var tickets: [ArchiveTicket] = [], pending: [Signal<Bool, NoError>] = []
            for (file, archive) in files where !archive.isStored(in: engine) {
                if !protect, let note = ArchiveTicket.note(archive, owner: owner, peer: peerId, message: nil),
                   let ticket = ArchiveTicket(note, create: true) { tickets.append(ticket) }
                else { pending.append(store(archive, reference: .standalone(media: file), peer: peerId, engine: engine)) }
            }
            let ready: Signal<Bool, NoError> = pending.isEmpty ? .single(true) : combineLatest(pending) |> map { !$0.contains(false) }
            return ready |> mapToSignal { ready in
                guard ready else { tickets.forEach { $0.discard() }; return .single([]) }
                return enqueue() |> beforeNext { recover(tickets, engine, ids: $0.compactMap { $0 }[...]) }
            }
        }
    }

    public struct PreparedImage {
        fileprivate let data: Data, dimensions: PixelDimensions, asFile: Bool

        fileprivate init?(_ bytes: Data, limit dimension: CGFloat = DeviceSettings.photoDimension) {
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
            TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: resource.fileId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: resource.size, attributes: [.FileName(fileName: "image.png"), .ImageSize(size: dimensions)], alternativeRepresentations: [])
        }

        public static func attachment(for preview: LoomPixelImage?) -> EngineRawMedia {
            if let preview, needsFile(preview.size) { return png(LocalFileMediaResource(fileId: 0), PixelDimensions(preview.size)) }
            return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }

        fileprivate func photo(_ resource: TelegramMediaResource, id: Int64) -> TelegramMediaImage {
            let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }

        public func store(in engine: TelegramEngine) -> EngineRawMedia {
            let resource = LocalFileMediaResource(fileId: arc4random64(), size: Int64(data.count))
            engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
            if asFile { return Self.png(resource, dimensions) }
            return photo(resource, id: resource.fileId)
        }
    }

    private static func store(_ archive: LocalFileArchiveMediaResource, reference: FileMediaReference, peer: EnginePeer.Id, engine: TelegramEngine) -> Signal<Bool, NoError> {
        let fetch = engine.resources.fetch(reference: reference.resourceReference(archive), userLocation: .peer(peer), userContentType: .file, reportResultStatus: true)
        let finished: Signal<Void, NoError> = fetch |> map { _ in () } |> `catch` { _ in .single(()) } |> then(.single(()))
        return finished |> take(1) |> map { archive.finishStorage(in: engine) }
    }

    private static func storeArchive(_ archive: LocalFileArchiveMediaResource, id: EngineMessage.Id, ticket: ArchiveTicket, engine: TelegramEngine) {
        let message = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: id))
        let attachment = message |> map { message -> FileMediaReference? in
            guard let message = message?._asMessage(), message.id == id, let file = message.media.first as? TelegramMediaFile,
                  archive.isEqual(to: file.resource) else { return nil }
            return .message(message: MessageReference(message), media: file)
        } |> distinctUntilChanged(isEqual: { ($0 == nil) == ($1 == nil) })
        let result = attachment |> mapToSignal { reference -> Signal<Bool?, NoError> in
            guard let reference else { return .single(nil) }
            return store(archive, reference: reference, peer: id.peerId, engine: engine) |> map(Optional.some)
        }
        _ = (result |> take(1)).startStandalone(next: { stored in
            if stored == true { ticket.discard(); archive.finishStorage(in: engine) }
            if stored == nil { recover([ticket], engine, transferring: true) }
        })
    }

    private static func recover(_ tickets: [ArchiveTicket], _ engine: TelegramEngine, ids: ArraySlice<EngineMessage.Id>? = nil, transferring: Bool = false) {
        guard !tickets.isEmpty else { return }
        guard let ids else {
            _ = (engine.messages.unsentMessageIds() |> take(1)).startStandalone(next: { recover(tickets, engine, ids: Array($0)[...], transferring: transferring) })
            return
        }
        guard !ids.isEmpty else { return tickets.forEach { $0.discard() } }
        let batch = ids.prefix(16), owner = ArchiveTicket.owner(engine.account)
        _ = engine.data.get(EngineDataList(batch.map(TelegramEngine.EngineData.Item.Messages.Message.init(id:)))).startStandalone(next: { messages in
            var remaining = tickets
            for message in messages.compactMap({ $0?._asMessage() }) where !remaining.isEmpty {
                let id = message.id
                guard let file = message.media.first as? TelegramMediaFile, let archive = file.resource as? LocalFileArchiveMediaResource,
                      let note = ArchiveTicket.note(archive, owner: owner, peer: id.peerId, message: id) else { continue }
                if let index = remaining.firstIndex(where: { $0.url.path == note.path }) {
                    storeArchive(archive, id: id, ticket: remaining.remove(at: index), engine: engine)
                } else if let index = remaining.firstIndex(where: { $0.matches(note, transferring: transferring) }) {
                    let ticket = remaining.remove(at: index), bound = ArchiveTicket(note, create: true)
                    if bound != nil { ticket.discard() }
                    storeArchive(archive, id: id, ticket: bound ?? ticket, engine: engine)
                }
            }
            recover(remaining, engine, ids: ids.dropFirst(batch.count), transferring: transferring)
        })
    }

    public static func resumeArchives(_ engine: TelegramEngine) {
        Queue.concurrentBackgroundQueue().async {
            recover(PlatformFiles.queuedMarks(owner: ArchiveTicket.owner(engine.account)).compactMap { ArchiveTicket($0, create: false) }, engine)
        }
    }

    public static func prepareImage(_ data: Data) -> Signal<PreparedImage?, NoError> {
        deferred { .single(PreparedImage(data)) } |> runOn(resourcesQueue)
    }

    public static func generateMedia(for container:MediaSenderContainer, account: Account, isSecretRelated: Bool, isCollage: Bool = false, isUniquelyReferencedTemporaryFile: Bool = true, customPreview: String? = nil, photoLimit: CGFloat = DeviceSettings.photoDimension, runQueue: Queue? = resourcesQueue, preferredRandomId: Int64? = nil) -> Signal<(EngineRawMedia,String), NoError> {
        let signal = Signal<(EngineRawMedia, String), NoError> { subscriber in
            let path = container.path
            let source = Platform.current.regularFiles.isLink(path) ? URL(fileURLWithPath: path).followingLinks.path : path
            let randomId = preferredRandomId ?? arc4random64()

            func previews(_ path: String) -> [TelegramMediaImageRepresentation] {
                return previewForFile(path, isSecretRelated: isSecretRelated, account: account)
            }

            func file(mimeType: String, resource: TelegramMediaResource, previews: [TelegramMediaImageRepresentation], attributes: [TelegramMediaFileAttribute], videoCover: TelegramMediaImage? = nil, size: Int64? = nil) -> TelegramMediaFile {
                return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil,
                                         resource: resource, previewRepresentations: previews, videoThumbnails: [], videoCover: videoCover,
                                         immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: [])
            }

            func fileMedia(isMedia: Bool) -> TelegramMediaFile {
                let mimeType = resolvedMIMEType(for: container)
                let attributes = fileAttributes(for: mimeType, path: path, isMedia: isMedia, inCollage: isCollage, fileName: container.fileName)
                let resource: TelegramMediaResource
                if PendingVideoRenders.shared.info(for: path) != nil {
                    resource = LocalFileVideoMediaResource(randomId: randomId, path: path, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile)
                } else {
                    resource = LocalFileReferenceMediaResource(localFilePath: source, randomId: randomId, size: engineFileSize(source))
                }
                return file(mimeType: mimeType, resource: resource, previews: previews(path), attributes: attributes)
            }

            func recordingResource(_ id: Int64?) -> TelegramMediaResource {
                if let id, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    let resource = LocalFileMediaResource(fileId: container.isOneTime ? randomId : id, size: engineFileSize(path), isSecretRelated: isSecretRelated)
                    TelegramEngine(account: account).resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
                    return resource
                }
                return LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile, size: engineFileSize(path))
            }

            let media: EngineRawMedia
            if path.isDirectory {
                let staging = container is ArchiverSenderContainer
                let resource = LocalFileArchiveMediaResource(randomId: randomId, path: path, isStagingDirectory: staging)
                let name = staging ? "Telegram Archive" : (container.fileName ?? path.nsstring.lastPathComponent)
                media = file(mimeType: "application/zip", resource: resource, previews: [], attributes: [.FileName(fileName: name + ".zip")])
            } else if container.isFile {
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
                } else if mimeType.hasPrefix("image/"), !mimeType.hasSuffix("gif"), let imageData = previewData(for: mimeType, path: path) {
                    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("tg_image_\(UUID().uuidString).jpeg")
                    if let image = PreparedImage(imageData, limit: photoLimit), !image.asFile, FileManager.default.createFile(atPath: temporary.path, contents: image.data) {
                        let resource = LocalFileReferenceMediaResource(localFilePath: temporary.path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile)
                        media = image.photo(resource, id: randomId)
                    } else {
                        media = fileMedia(isMedia: true)
                    }
                } else if MediaFileKinds.isSentAsFilm(mimeType: mimeType) || mimeType.hasPrefix("image/gif") {
                    let attributes = fileAttributes(for: mimeType, path: path, isMedia: true, inCollage: isCollage, fileName: container.fileName)
                    let resource: TelegramMediaResource
                    let videoCover: TelegramMediaImage?
                    if mimeType.hasPrefix("video") {
                        videoCover = customPreview.map { preview in
                            let representations = previewForFile(preview, isSecretRelated: isSecretRelated, account: account, isCover: true)
                            return TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        }
                        let isEdited = PendingVideoRenders.shared.info(for: path) != nil || EditedPhotoVideos.shared.contains(path: path)
                        resource = LocalFileVideoMediaResource(randomId: randomId, path: source, isUniquelyReferencedTemporaryFile: isEdited && isUniquelyReferencedTemporaryFile)
                    } else {
                        videoCover = nil
                        resource = LocalFileGifMediaResource(randomId: randomId, path: path)
                    }
                    let pictures = previews(path)
                    media = file(mimeType: "video/mp4", resource: resource, previews: pictures, attributes: attributes, videoCover: videoCover, size: pictures.isEmpty ? engineFileSize(source) : nil)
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

    static func songAttribute(_ song: PlatformAudioFile) -> TelegramMediaFileAttribute {
        .Audio(isVoice: false, duration: Int(song.duration), title: song.title.trimmed.isEmpty ? nil : song.title, performer: song.performer.trimmed.isEmpty ? nil : song.performer, waveform: nil)
    }

    public static func fileAttributes(for mime:String, path:String, isMedia:Bool = false, inCollage: Bool = false, fileName: String? = nil) -> [TelegramMediaFileAttribute] {
        let name = fileName ?? path.nsstring.lastPathComponent
        let filename = TelegramMediaFileAttribute.FileName(fileName: name)
        if mime.hasPrefix("audio/") { return [songAttribute(MediaDecodeFiles.current.audio(path: path)), filename] }
        var videoFileName: TelegramMediaFileAttribute { .FileName(fileName: name.nsstring.deletingPathExtension.appending(".mp4")) }

        if mime.hasPrefix("video"), isMedia {
            let pending = PendingVideoRenders.shared.info(for: path)
            let video = pending.map { ($0.duration, $0.dimensions, $0.hasAudio) } ?? MediaDecodeFiles.current.video(path: path).map { ($0.duration, $0.size, $0.hasAudio) }
            if let (duration, size, hasAudio) = video {
                var attrs: [TelegramMediaFileAttribute] = [
                    .Video(duration: duration, size: PixelDimensions(size), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), videoFileName
                ]
                if pending == nil, !mime.hasSuffix("mp4") {
                    attrs.append(.hintFileIsLarge)
                }
                if !inCollage, !hasAudio, pending != nil || !EditedPhotoVideos.shared.contains(path: path) {
                    attrs.append(.Animated)
                }
                return attrs
            }
        }

        let isGif = mime.hasSuffix("gif") && isMedia
        guard isGif || mime.hasPrefix("image") else { return [filename] }
        let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path))
        let decoded = data.flatMap { ImageDecodeClient.shared.decodeSynchronously($0, options: ImageDecodeOptions(probeOnly: true)) }
        if isGif {
            let video = TelegramMediaFileAttribute.Video(duration: 0, size: (decoded?.originalSize ?? .zero).pixel, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
            return inCollage ? [video, videoFileName] : [video, .Animated, videoFileName]
        }
        guard let data, let decoded else { return [filename] }
        let size = decoded.orientation >= 5 ? NSSize(width: decoded.originalSize.height, height: decoded.originalSize.width) : decoded.originalSize
        var attrs: [TelegramMediaFileAttribute] = [.ImageSize(size: size.pixel), filename]
        if mime == "image/webp", !isMedia, !inCollage, data.count < 2 * 1024 * 1024, size.width * size.height <= 2560 * 2560 { attrs.append(.Sticker(displayText: "", packReference: nil, maskData: nil)) }
        return attrs
    }
    
    public static func forwardMessages(messageIds:[EngineMessage.Id], context: any AccountContextProtocol, peerId:EnginePeer.Id, threadId: Int64?, hideNames: Bool = false, hideCaptions: Bool = false, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, sendPaidMessageStars: StarsAmount? = nil) -> Signal<[EngineMessage.Id?], NoError> {
        var attributes = deliveryAttributes(peerId, account: context.account.id.int64, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, paidStars: sendPaidMessageStars)
        if hideNames || hideCaptions {
            attributes.append(ForwardOptionsMessageAttribute(hideNames: hideNames || hideCaptions, hideCaptions: hideCaptions))
        }
        let messages = messageIds.sorted().map { EnqueueMessage.forward(source: $0, threadId: threadId, grouping: messageIds.count > 1 ? .auto : .none, attributes: attributes, correlationId: nil) }
        return enqueue(messages: messages, context: context, peerId: peerId)
    }
    
    public static func shareContact(context: any AccountContextProtocol, peerId:EnginePeer.Id, media:EngineRawMedia, replyId: EngineMessageReplySubject?, threadId: Int64?, sendPaidMessageStars: StarsAmount? = nil) -> Signal<[EngineMessage.Id?], NoError>  {
        let attributes = deliveryAttributes(peerId, account: context.account.id.int64, paidStars: sendPaidMessageStars)
        return enqueue(messages: [EnqueueMessage.message(text: "", attributes: attributes, inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])], context: context, peerId: peerId)
    }
    
    public static func enqueue(media:[MediaSenderContainer], context: any AccountContextProtocol, peerId:EnginePeer.Id, replyId: EngineMessageReplySubject?, threadId: Int64?, replyStoryId: EngineStoryId? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, query: String? = nil, isSpoiler: Bool = false, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, leadingText: Bool = false, sendPaidMessageStars: StarsAmount? = nil) ->Signal<[EngineMessage.Id?], NoError> {
        let senders = media.map { path in
            var attributes = deliveryAttributes(peerId, account: context.account.id.int64, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, effect: messageEffect, paidStars: sendPaidMessageStars, isSpoiler: isSpoiler, leadingText: leadingText)
            if path.isOneTime { attributes.append(AutoremoveTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: 0)) }
            return generateMedia(for: path, account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> mapToSignal { [attributes] media, caption -> Signal<[EngineMessage.Id?], NoError> in
                let message = EnqueueMessage.message(text: caption, attributes: attributes, inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                return path.enqueuing(enqueue(messages: [message], context: context, peerId: peerId, customChatContents: customChatContents))
            }
        }
        return combineLatest(senders) |> deliverOnMainQueue |> map { $0.flatMap { $0 } } |> take(1)
    }

    public static func enqueue(media:EngineRawMedia, context: any AccountContextProtocol, peerId:EnginePeer.Id, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: EngineStoryId? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, query: String? = nil, collectionId: EngineItemCollectionId? = nil, customChatContents: ChatCustomContentsProtocol? = nil, sendPaidMessageStars: StarsAmount? = nil, observedResult: ((Int, [EngineMessage.Id?]) -> Void)? = nil) ->Signal<[EngineMessage.Id?],NoError> {
        return enqueue(media: [media], caption: ChatTextInputState(), context: context, peerId: peerId, replyId: replyId, threadId: threadId, replyStoryId: replyStoryId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, collectionId: collectionId, customChatContents: customChatContents, sendPaidMessageStars: sendPaidMessageStars, observedResult: observedResult)
    }

    public static func canHaveSpoiler(_ media: EngineRawMedia) -> Bool {
        guard let file = media as? TelegramMediaFile else { return media is TelegramMediaImage }
        return file.isVideo && !file.isInstantVideo && !file.isSticker && !file.isAnimatedSticker
    }

    public static func enqueue(media:[EngineRawMedia], caption: ChatTextInputState, context: any AccountContextProtocol, peerId:EnginePeer.Id, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: EngineStoryId? = nil, isCollage: Bool = false, additionText: ChatTextInputState? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, query: String? = nil, collectionId: EngineItemCollectionId? = nil, isSpoiler: Bool = false, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, leadingText: Bool = false, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, spoilerIndices: Set<Int> = [], observedResult: ((Int, [EngineMessage.Id?]) -> Void)? = nil) ->Signal<[EngineMessage.Id?],NoError> {
        let dynamicEmojiOrder = context.stickerSettings.dynamicPackOrder
        let attributes: [EngineMessage.Attribute] = [textEntities(for: caption, peerId: peerId)] + deliveryAttributes(peerId, account: context.account.id.int64, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, effect: messageEffect, suggestPost: suggestPost, paidStars: sendPaidMessageStars, isSpoiler: isSpoiler, leadingText: leadingText)
        let groupingKeys = isCollage ? media.albums.flatMap { [Int64?](repeating: arc4random64(), count: $0.count) } : media.map { _ in nil }
        let captioned = media.firstIndex(where: \.isInteractiveMedia) ?? media.count - 1
        var messages = media.enumerated().map { i, media in
            let hidesOne = !isSpoiler && spoilerIndices.contains(i) && canHaveSpoiler(media)
            let messageAttributes = hidesOne ? attributes + [MediaSpoilerMessageAttribute()] : attributes
            return EnqueueMessage.message(text: i == captioned ? caption.inputText : "", attributes: messageAttributes, inlineStickers: caption.inlineMedia, mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: groupingKeys[i], correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? collectionId.map { [$0] } ?? [] : [])
        }
        if let input = additionText {
            let input = input.attributes.isEmpty ? ChatTextInputState(inputText: input.inputText.trimmed) : input
            let mapped = input.splitParts(limit: 4096).map { subState -> EnqueueMessage in

                let attributes: [EngineMessage.Attribute] = [textEntities(for: subState, peerId: peerId)] + deliveryAttributes(peerId, account: context.account.id.int64, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, paidStars: sendPaidMessageStars)
                return EnqueueMessage.message(text: subState.inputText, attributes: attributes, inlineStickers: subState.inlineMedia, mediaReference: nil, threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? subState.upstairCollections : [])
            }
            messages.insert(contentsOf: mapped, at: 0)
        }
        let expectedCount = messages.count
        return enqueue(messages: messages, context: context, peerId: peerId, customChatContents: customChatContents) |> deliverOnMainQueue |> take(1) |> beforeNext { observedResult?(expectedCount, $0) }
    }

    private static func textEntities(for state: ChatTextInputState, peerId: EnginePeer.Id) -> TextEntitiesMessageAttribute {
        let parsing: [MessageTextEntityType] = peerId.namespace == Namespaces.Peer.SecretChat ? [.Url, .Hashtag] : [.Hashtag]
        return TextEntitiesMessageAttribute(entities: state.messageTextEntities(parsing, extractDates: peerId.namespace == Namespaces.Peer.CloudUser))
    }

    public static func deliveryAttributes(_ peerId: EnginePeer.Id, account: Int64, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, query: String? = nil, effect: AvailableMessageEffects.MessageEffect? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, paidStars: StarsAmount?, isSpoiler: Bool = false, leadingText: Bool = false) -> [EngineMessage.Attribute] {
        var attributes: [EngineMessage.Attribute] = []
        if AccountPreferences(account).isChannelMessagesMuted(peerId) || silent {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if let atDate {
            attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(min(atDate.timeIntervalSince1970, Double(scheduleWhenOnlineTimestamp))), repeatPeriod: repeatPeriod))
        }
        if let query, !query.isEmpty { attributes.append(EmojiSearchQueryMessageAttribute(query: query)) }
        if let effect { attributes.append(EffectMessageAttribute(id: effect.id)) }
        if let suggestion = suggestPost?.attribute { attributes.append(suggestion) }
        if let paidStars { attributes.append(PaidStarsMessageAttribute(stars: paidStars, postponeSending: false)) }
        if isSpoiler { attributes.append(MediaSpoilerMessageAttribute()) }
        if leadingText { attributes.append(InvertMediaMessageAttribute()) }
        return attributes
    }
}
