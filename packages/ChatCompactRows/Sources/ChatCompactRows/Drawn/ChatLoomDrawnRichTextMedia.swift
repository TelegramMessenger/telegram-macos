import ChatModeTypes
import ChatCore; import FeatureNavigation
import PlatformServices
import InstantPageRendering
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import HostedRows
import LoomUI; import Colors

public enum ChatLoomDrawnRichTextSlides {
    private struct MediaState {
        var pages: [Int: Int] = [:]
        var revealed = Set<Int>()
    }

    private final class InteractionState {
        var messages: [MessageId: MediaState] = [:]
        var order: [MessageId] = []

        func update(_ id: MessageId, _ change: (inout MediaState) -> Void) {
            order.removeAll { $0 == id }
            order.append(id)
            change(&messages[id, default: MediaState()])
            if order.count > 64 { messages[order.removeFirst()] = nil }
        }
    }

    private static let active = NSMapTable<ChatInteraction, InteractionState>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    private static func mediaState(_ item: HostedRowItem?) -> MediaState? {
        guard let item = item as? any ChatDrawnRichDocumentRow, let message = item.message else { return nil }
        return active.object(forKey: item.chatInteraction)?.messages[message.id]
    }

    public static func page(_ item: HostedRowItem?, first: Int, slides: [InstantPageMedia]) -> Int {
        guard let media = mediaState(item)?.pages[first] else { return 0 }
        return slides.firstIndex(where: { $0.index == media }) ?? 0
    }

    public static func isRevealed(_ index: Int, in item: HostedRowItem?) -> Bool {
        mediaState(item)?.revealed.contains(index) == true
    }

    public static func reveal(_ index: Int, in item: any ChatDrawnRichDocumentRow) {
        update(item) { $0.revealed.insert(index) }
    }

    public static func navigate(_ item: any ChatDrawnRichDocumentRow, first: Int, page next: Int) {
        guard let slides = ChatLoomDrawnRichText.slideshow(first, in: item.richDocumentLayout)?.slideshowMedias,
              slides.indices.contains(next), next != page(item, first: first, slides: slides) else { return }
        update(item) { $0.pages[first] = slides[next].index }
    }

    private static func update(_ item: any ChatDrawnRichDocumentRow, _ change: (inout MediaState) -> Void) {
        guard let id = item.message?.id else { return }
        let state = active.object(forKey: item.chatInteraction) ?? InteractionState()
        state.update(id, change)
        active.setObject(state, forKey: item.chatInteraction)
        ChatLoomDrawnRichTextRefresh.invalidate(item)
    }

}

extension ChatLoomDrawnRichText {
    public static func draggableFile(in item: any ChatDrawnRichDocumentRow, anchors: [(id: String, frame: CGRect)], at point: CGPoint) -> (Media, Message, CGRect)? {
        guard let anchor = anchors.last(where: {
            ($0.id.hasPrefix("richtext:file:") || $0.id.hasPrefix("richtext:media:")) && $0.frame.contains(point)
        }), let index = anchor.id.split(separator: ":").last.flatMap({ Int($0) }),
           let file = item.richMedia(index)?.media as? TelegramMediaFile,
           (anchor.id.hasPrefix("richtext:file:") || file.isMusic),
           let (parent, parameters) = mediaConfig(item, file, anchor.frame.size, index, isFile: anchor.id.hasPrefix("richtext:file:")),
           (parameters as? ChatFileLayoutParameters)?.isCopyProtected != true,
           ChatLoomDrawnRichActions.status(file, parent: parent, context: item.context) == .Local else { return nil }
        return (file, parent, anchor.frame)
    }

    public static func addAudio(_ index: Int, element: ChatLoomDrawnElement, host: any ChatDrawnRichDocumentRow, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let file = host.richMedia(index)?.media as? TelegramMediaFile,
              let (parent, parameters) = mediaConfig(host, file, element.frame.size, index) else { return false }
        let frame = element.frame
        let slot = "rt\(index)"
        _ = parameters.makeLabelsForWidth(frame.width)
        if let music = parameters as? ChatMediaMusicLayoutParameters {
            let token = "\(ChatLoomDrawnWebpage.messageToken(parent))_\(slot)"
            return ChatLoomDrawnWebpageMedia.addMusic(file, parameters: music, parent: parent, account: host.context.account, rect: frame,
                                                       token: token, slot: slot, id: element.id, to: &chrome)
        }
        if let voice = parameters as? ChatMediaVoiceLayoutParameters {
            return ChatLoomDrawnRichMediaStatus.addVoice(file, parameters: voice, message: parent, slot: slot, rect: frame,
                                                         id: element.id, to: &chrome)
        }
        return false
    }

    public static func addFile(_ index: Int, element: ChatLoomDrawnElement, host: any ChatDrawnRichDocumentRow, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let media = host.richMedia(index),
              let file = media.media as? TelegramMediaFile,
              let (parent, config) = mediaConfig(host, file, element.frame.size, index, isFile: true),
              let parameters = config as? ChatFileLayoutParameters else { return false }
        _ = parameters.makeLabelsForWidth(element.frame.width)
        guard let name = parameters.name else { return false }
        let rect = element.frame
        let id = element.id
        let thumb = file.previewRepresentations.first
        if let thumb {
            let frame = CGRect(x: rect.minX, y: rect.minY, width: 70, height: 70)
            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 8), imageSize: thumb.dimensions.size,
                                                     boundingSize: frame.size)
            let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
            let account = host.context.account
            let token = "rtFile:\(file.resource.id.stringRepresentation):\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
            let source = ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
                chatMessageImageFile(account: account, fileReference: reference, progressive: false, scale: scale, synchronousLoad: false)
            }, arguments: arguments))
            var image = ChatLoomDrawnElement.source(id + ".thumb", source, frame, mode: "stretch")
            image.extra["pc"] = .bool(parameters.isCopyProtected)
            guard chrome.element(image) else { return false }
        }
        let center = floorToScreenPixels(System.backingScale, rect.height / 2)
        let nameFrame = CGRect(origin: CGPoint(x: rect.minX + (thumb == nil ? 50 : 80),
                                               y: rect.minY + (thumb == nil ? 1 : center - name.size.height - 2)),
                               size: name.size)
        let token = "rtName:\(ChatLoomDrawnWebpage.messageToken(parent)):\(index):\(host.presentation.scaleFactor):\(name.size.width):\(parameters.presentation.text.argb)"
        let nameSource = ChatLoomDrawnWebpageMedia.textNodeName(name, token: token)
        guard chrome.element(.source(id + ".name", nameSource, nameFrame, mode: "stretch")) else { return false }
        guard ChatLoomDrawnRichMediaStatus.addFile(file, parameters: parameters, message: parent, slot: "rt\(index)",
                                                   rect: rect, id: id, approximate: true, to: &chrome) else { return false }
        chrome.anchor("richtext:file:\(index)", rect)
        if !parameters.isCopyProtected, let action = chrome.extras.parts.last, action.suffix == id + ".af" {
            let label = action.text
            chrome.anchor("richtext:finder:\(index)", CGRect(origin: label.origin, size: label.drawingSize))
        }
        return true
    }

    static func openStickerPack(_ file: TelegramMediaFile, in item: any ChatDrawnRichDocumentRow) -> Bool {
        guard let reference = file.stickerReference, let message = item.message else { return false }
        return item.context.showStickerPacks([.stickers(reference)], peerId: message.id.peerId)
    }

    public static func activateMedia(_ index: Int, action: String, in item: any ChatDrawnRichDocumentRow) -> Bool {
        guard let media = item.richMedia(index) else { return false }
        if action == "reveal" {
            ChatLoomDrawnRichTextSlides.reveal(index, in: item)
            return true
        }
        let isFile = action == "file" || action == "finder"
        if !isFile, let file = media.media as? TelegramMediaFile, ChatLoomDrawnRichTextContent.hostsSticker(file) {
            return openStickerPack(file, in: item)
        }
        guard let (parent, parameters) = mediaConfig(item, media.media, .zero, index, isFile: isFile) else { return false }
        if action == "finder", let file = media.media as? TelegramMediaFile, let parameters = parameters as? ChatFileLayoutParameters,
           !parameters.isCopyProtected, lockdownFileRule(file) == .allow {
            showInFinder(file, account: item.context.account)
            return true
        }
        if action == "transfer", let image = media.media as? TelegramMediaImage,
           let status = ChatLoomDrawnRichActions.status(image, parent: parent, context: item.context) {
            switch status {
            case .Fetching, .Paused:
                ChatLoomDrawnRichActions.cancel(image, parent: parent, parameters: parameters, context: item.context)
                return true
            default:
                break
            }
        }
        return ChatLoomDrawnRichActions.node(media.media, parent: parent, parameters: parameters, context: item.context)
    }

    public static func mapSnapshot(_ map: TelegramMediaMap, size: CGSize) -> MapSnapshotMediaResource {
        let scale: CGFloat = 2.0
        var pw = max(1, Int((size.width > 0 ? size.width : 320) * scale))
        var ph = max(1, Int((size.height > 0 ? size.height : 120) * scale))
        let maxW = 1280
        if pw > maxW {
            ph = Int(CGFloat(ph) * CGFloat(maxW) / CGFloat(pw))
            pw = maxW
        }
        return MapSnapshotMediaResource(map: map, width: Int32(pw), height: Int32(ph), zoom: 15)
    }

    static func mediaConfig(_ item: any ChatDrawnRichDocumentRow, _ media: Media, _ size: CGSize, _ mediaIndex: Int, isFile: Bool = false) -> (parent: Message, parameters: ChatMediaLayoutParameters)? {
        guard let message = item.message else { return nil }
        let context = item.context
        let interaction = item.chatInteraction
        let parent = message.withUpdatedMedia([media])
        let presentation = ChatMediaPresentation.make(for: parent, account: context.account, renderType: .bubble, theme: item.presentation)
        let automaticDownload = item.richDocumentDownload.isDownloable(message.withUpdatedMedia([media]))
        if let map = media as? TelegramMediaMap {
            let resource = mapSnapshot(map, size: size)
            let parameters = ChatMediaMapLayoutParameters(map: map, resource: resource, presentation: presentation, automaticDownload: true, execute: {
                openLocationPreview(context: context, map: map, peer: parent.effectiveAuthor, messageId: parent.id)
            }, imageSize: size.width > 0 && size.height > 0 ? size : nil, cornerRadius: item.richDocumentBubbled ? 0 : 8)
            return (parent, parameters)
        }
        if isFile, let file = media as? TelegramMediaFile {
            let parameters = ChatMediaLayoutParameters.layout(
                for: file,
                isWebpage: true,
                chatInteraction: interaction,
                presentation: presentation,
                automaticDownload: automaticDownload,
                isIncoming: parent.isIncoming(context.account, true),
                isFile: true,
                autoplayMedia: item.richDocumentAutoplay,
                isChatRelated: true,
                isCopyProtected: message.isCopyProtected(cachedData: interaction.presentation.cachedData)
            )
            return (parent, parameters)
        }
        if let file = media as? TelegramMediaFile, file.isMusic || file.isVoice {
            var audioParent = parent
            var isWebpage = true
            if file.isMusic {
                let medias = item.richDocumentLayout.allMedias().filter { ($0.media as? TelegramMediaFile)?.isMusic == true }
                let messages = expandSharedMediaMessages([message], where: sharedMediaPredicate(for: .music))
                if let index = medias.firstIndex(where: { $0.index == mediaIndex }), index < messages.count {
                    audioParent = messages[index]
                    isWebpage = false
                }
            }
            let parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: isWebpage, chatInteraction: interaction, presentation: presentation, automaticDownload: automaticDownload, isIncoming: audioParent.isIncoming(context.account, true), autoplayMedia: item.richDocumentAutoplay, isChatRelated: true)
            parameters.feedInteraction = interaction
            parameters.chatLocationInput = interaction.chatLocationInput
            parameters.chatMode = interaction.mode
            return (audioParent, parameters)
        }
        weak var weakParameters: ChatMediaGalleryParameters?
        let parameters = ChatMediaGalleryParameters(
            showMedia: { [weak item] _ in
                guard let item, let realParent = item.message else { return }
                let medias = item.richDocumentLayout.allMedias().filter {
                    $0.media is TelegramMediaImage || (($0.media as? TelegramMediaFile)?.isVideo ?? false)
                }
                guard let firstIndex = medias.firstIndex(where: { $0.index == mediaIndex })
                    ?? medias.firstIndex(where: { $0.media.isEqual(to: media) }) else { return }
                item.context.openGallery(.instant(medias.map { .init(index: $0.index, media: $0.media, webpage: $0.webpage) }, index: firstIndex, parent: realParent), interactions: weakParameters)
            },
            showMessage: { _ in },
            isWebpage: true,
            media: media,
            automaticDownload: automaticDownload,
            autoplayMedia: item.richDocumentAutoplay
        )
        parameters.feedInteraction = interaction
        weakParameters = parameters
        return (parent, parameters)
    }
}
