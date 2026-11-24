import Cocoa
import AudioPlayerCore
import ChatModeTypes
import DocumentXPC
import InAppSettings
import Localization
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramUtils
import TGUIKit

enum ChatLoomDrawnRichActions {
    static let fetchLimit = 64
    private static var fetches: [String: Disposable] = [:]
    private static var fetchOrder: [String] = []
    private static let openFile = MetaDisposable()

    static func reveal(_ parameters: ChatMediaLayoutParameters?, parent: Message) -> Bool {
        guard let parameters, parameters.canReveal else { return false }
        parameters.revealMedia(parent)
        return true
    }

    static func webMedia(_ layout: WPMediaLayout, morph: @escaping () -> NSView?) -> Bool {
        guard layout.isMediaClickable, layout.uniqueGift == nil else {
            layout.invokeAction(morphSource: morph)
            return true
        }
        return node(layout.media, parent: layout.parent, parameters: layout.parameters, context: layout.context)
    }

    static func isPending(_ parent: Message) -> Bool {
        parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed)
    }

    static func status(_ media: Media, parent: Message, context: any AccountContextProtocol) -> MediaResourceStatus? {
        if isPending(parent) { return .Fetching(isActive: true, progress: 0) }
        let signal: Signal<MediaResourceStatus, NoError>
        if let image = media as? TelegramMediaImage {
            signal = chatMessagePhotoStatus(account: context.account, photo: image, approximateSynchronousValue: true)
        } else if let file = media as? TelegramMediaFile {
            signal = chatMessageFileStatus(context: context, message: parent, file: file, approximateSynchronousValue: true)
        } else {
            return nil
        }
        var result: MediaResourceStatus?
        signal.start(next: { value in
            if result == nil { result = value }
        }).dispose()
        return result
    }

    static func node(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) -> Bool {
        if let map = parameters as? ChatMediaMapLayoutParameters {
            map.execute()
            return true
        }
        if let voice = parameters as? ChatMediaVoiceLayoutParameters {
            guard !isPending(parent) else { return true }
            openVoice(voice, parent: parent, context: context)
            return true
        }
        if let music = parameters as? ChatMediaMusicLayoutParameters {
            guard !isPending(parent) else { return true }
            openMusic(music, parent: parent, context: context)
            return true
        }
        if parameters is ChatFileLayoutParameters, let file = media as? TelegramMediaFile {
            switch status(file, parent: parent, context: context) {
            case .Fetching?, .Paused?:
                cancel(file, parent: parent, parameters: parameters, context: context)
            case .Remote?:
                fetch(file, parent: parent, context: context)
            case .Local?:
                open(file, parent: parent, parameters: parameters, context: context)
            case nil:
                return false
            }
            return true
        }
        guard let parameters else { return false }
        let sensitive = parent.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
        if (parent.isMediaSpoilered || parameters.forceSpoiler || sensitive) && !parameters.isRevealed, parameters.canReveal {
            parameters.revealMedia(parent)
            return true
        }
        if let file = media as? TelegramMediaFile, file.isVideo, file.isStreamable, !isPending(parent), parent.id.peerId.namespace != Namespaces.Peer.SecretChat {
            show(media, parent: parent, parameters: parameters)
            return true
        }
        switch status(media, parent: parent, context: context) {
        case .Remote?:
            fetch(media, parent: parent, context: context)
        case .Local?:
            show(media, parent: parent, parameters: parameters)
        default:
            break
        }
        return true
    }

    static func report(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters?) {
        if let kind = EngineFeedMediaKind(media: media) {
            parameters?.feedInteraction?.reportFeedEvent?(parent.id, .openMedia(kind))
        }
    }

    static func show(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters) {
        if (parent.isMediaSpoilered || parameters.forceSpoiler) && !parameters.isRevealed {
            parameters.revealMedia(parent)
        } else {
            report(media, parent: parent, parameters: parameters)
            parameters.showMedia(parent)
        }
    }

    static func key(_ media: Media, parent: Message) -> String {
        "\(parent.id.peerId.toInt64())_\(parent.id.namespace)_\(parent.id.id)/\(media.id.map { "\($0.namespace)_\($0.id)" } ?? "m")"
    }

    static func store(_ id: String, _ disposable: Disposable) {
        fetches.removeValue(forKey: id)?.dispose()
        fetchOrder.removeAll { $0 == id || fetches[$0] == nil }
        while fetches.count >= fetchLimit, !fetchOrder.isEmpty {
            fetches.removeValue(forKey: fetchOrder.removeFirst())?.dispose()
        }
        fetches[id] = disposable
        fetchOrder.append(id)
    }

    static func fetch(_ media: Media, parent: Message, context: any AccountContextProtocol) {
        let disposable = DisposableSet()
        if let file = media as? TelegramMediaFile, !file.isLocalResource {
            disposable.add(messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent), file: file, userInitiated: true).start())
        } else if let image = media as? TelegramMediaImage, !image.isLocalResource {
            disposable.add(chatMessagePhotoInteractiveFetched(account: context.account, imageReference: ImageMediaReference.message(message: MessageReference(parent), media: image)).start())
            if let video = image.video, !parent.containsSecretMedia {
                disposable.add(messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent), file: video, userInitiated: true).start())
            }
        } else {
            return
        }
        store(key(media, parent: parent), disposable)
    }

    static func cancel(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) {
        if isPending(parent) {
            let engine = context.engine.messages
            _ = context.account.postbox.transaction({ transaction -> Void in
                engine.deleteMessages(transaction: transaction, ids: [parent.id])
            }).start()
        }
        fetches.removeValue(forKey: key(media, parent: parent))?.dispose()
        if let parameters {
            parameters.cancelOperation(parent, media)
        } else if let file = media as? TelegramMediaFile {
            cancelFreeMediaFileInteractiveFetch(context: context, resource: file.resource)
        } else if let image = media as? TelegramMediaImage {
            chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: image)
        }
    }

    static func open(_ media: TelegramMediaFile, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) {
        openFile.set(nil)
        report(media, parent: parent, parameters: parameters)
        if lockdownFileRule(media) != .allow {
            ChatMediaUIHooks.shared.showQuickLookPreview(context, media, parent.chatStableId, nil)
            return
        }
        let ext = ((media.fileName ?? "") as NSString).pathExtension.lowercased()
        let documentFormat = DocumentFilePreview.format(extension: ext, mimeType: media.mimeType)
        if let documentFormat, documentFormat != "md", documentFormat != "markdown" {
            ChatMediaUIHooks.shared.showQuickLookPreview(context, media, parent.chatStableId, nil)
            return
        }
        if documentFormat == nil && (media.isGraphicFile || media.isVideoFile) {
            parameters?.showMedia(parent)
            return
        }
        let isMarkdown = documentFormat == "md" || documentFormat == "markdown"
        if #available(macOS 12.0, *), isMarkdown {
            let file = FileMediaReference.message(message: MessageReference(parent), media: media)
            openFile.set(ChatNavigationHooks.shared.openMarkdownDocument(context, file))
            return
        }
        ChatMediaUIHooks.shared.showQuickLookPreview(context, media, parent.chatStableId, nil)
    }

    static func openVoice(_ parameters: ChatMediaVoiceLayoutParameters, parent: Message, context: any AccountContextProtocol) {
        if parent.autoclearTimeout != nil, parent.id.peerId.namespace != Namespaces.Peer.SecretChat {
            report(parameters.media, parent: parent, parameters: parameters)
            showSingleTimeMedia(context: context, message: parent)
        } else if toggleAudio(parent, isSingle: parameters.isWebpage, resource: parameters.resource.id, context: context) {
        } else {
            let controller: APController
            if parameters.isWebpage {
                controller = APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: parameters.resource, name: L.audioController.voiceMessage, performer: parent.author?.displayTitle, duration: parameters.duration, id: parent.chatStableId, file: parameters.media as? TelegramMediaFile), streamable: false, volume: FastSettings.volumeRate)
            } else {
                controller = APChatVoiceController(context: context, chatLocationInput: parameters.chatLocationInput(parent), mode: parameters.chatMode, index: MessageIndex(parent), volume: FastSettings.volumeRate)
            }
            report(parameters.media, parent: parent, parameters: parameters)
            parameters.showPlayer(controller)
            controller.start()
        }
    }

    static func openMusic(_ parameters: ChatMediaMusicLayoutParameters, parent: Message, context: any AccountContextProtocol) {
        if toggleAudio(parent, isSingle: parameters.isWebpage, resource: parameters.resource.id, context: context) {
        } else {
            let controller: APController
            if parameters.isWebpage {
                controller = APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: parameters.resource, mimeType: parameters.file.mimeType, name: parameters.title, performer: parameters.performer, duration: parameters.file.duration, id: parent.chatStableId, file: parameters.file), streamable: true, volume: FastSettings.volumeRate)
            } else {
                controller = APChatMusicController(context: context, chatLocationInput: parameters.chatLocationInput(parent), mode: parameters.chatMode, index: MessageIndex(parent), volume: FastSettings.volumeRate)
            }
            report(parameters.media, parent: parent, parameters: parameters)
            parameters.showPlayer(controller)
            controller.start()
        }
    }

    private static func toggleAudio(_ message: Message, isSingle: Bool, resource: MediaResourceId, context: any AccountContextProtocol) -> Bool {
        guard let controller = ChatMediaUIHooks.shared.getAudioPlayer(context) else { return false }
        if isSingle {
            guard let song = controller.currentSong,
                  ChatLoomDrawnRichPlayback.matches(song, stableId: message.chatStableId, resource: resource) else { return false }
            return controller.playOrPause()
        }
        return controller.playOrPause(message.id)
    }

    static func article(_ layout: WPArticleLayout) -> Bool {
        if let image = layout.content.image, let representation = image.representationForDisplayAtSize(PixelDimensions(1280, 1280)) {
            var status: MediaResourceStatus?
            layout.context.account.postbox.mediaBox.resourceStatus(representation.resource, approximateSynchronousValue: true).start(next: { value in
                if status == nil { status = value }
            }).dispose()
            switch status {
            case .Remote?:
                let reference = layout.parent.adAttribute != nil
                    ? ImageMediaReference.message(message: MessageReference(layout.parent), media: image)
                    : ImageMediaReference.webPage(webPage: WebpageReference(layout.webPage), media: image)
                store("article/\(layout.parent.id)/\(image.imageId.id)", chatMessagePhotoInteractiveFetched(account: layout.context.account, imageReference: reference).start())
                return true
            case .Fetching?, .Paused?:
                chatMessagePhotoCancelInteractiveFetch(account: layout.context.account, photo: image)
                fetches.removeValue(forKey: "article/\(layout.parent.id)/\(image.imageId.id)")?.dispose()
                return true
            default:
                break
            }
        }
        openArticle(layout)
        return true
    }

    static func openArticle(_ layout: WPArticleLayout) {
        if layout.isLoadingStory { return }
        if layout.hasInstantPage {
            layout.chatInteraction.reportFeedEvent?(layout.parent.id, .openInstantView)
            ChatNavigationHooks.shared.openBrowserTab(layout.context, .instantView(url: layout.content.url, webPage: layout.parent.media[0] as! TelegramMediaWebpage, anchor: extractAnchor(from: layout.parent.text, matching: layout.content.url)))
            return
        }
        if layout.isGalleryAssemble {
            showChatGallery(context: layout.context, message: layout.parent, layout.historySource, type: .alone, chatMode: layout.chatInteraction.mode, chatLocation: layout.chatInteraction.chatLocation, cachedPeerData: layout.chatInteraction.presentation.cachedData, analyticsContext: layout.chatInteraction.captureAnalyticsContext())
        } else if layout.isStory {
            layout.openStory()
        } else if let wallpaper = layout.wallpaper {
            ChatHistoryLink.execute(inapp: wallpaper)
        } else if let link = layout.themeLink {
            ChatHistoryLink.execute(inapp: link)
        } else if !layout.content.url.isEmpty {
            let safe = layout.parent.webpagePreviewAttribute?.isSafe == true
            layout.chatInteraction.processMessageLink(ChatHistoryLink.external(link: layout.content.url, !safe), messageId: layout.parent.id)
        }
    }

    private static func videoTransfer(_ file: TelegramMediaFile, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) -> Bool {
        switch status(file, parent: parent, context: context) {
        case .Fetching?, .Paused?:
            cancel(file, parent: parent, parameters: nil, context: context)
        case .Remote?:
            fetch(file, parent: parent, context: context)
        case .Local?:
            return node(file, parent: parent, parameters: parameters, context: context)
        case nil:
            return false
        }
        return true
    }
}

extension ChatLoomDrawnRichActions {
    static func webpage(_ anchor: String, layout: WPLayout?, morph: @escaping () -> NSView?) -> Bool {
        guard let layout else { return false }
        switch anchor {
        case "webpage", "webpage:action":
            layout.invokeAction(morphSource: morph)
            return true
        case "webpage:whatThis":
            guard let modal = ChatHistoryUIHooks.shared.makeFragmentAdsInfoController(layout.context, layout.parent, layout.chatInteraction) else { return false }
            showModal(with: modal, for: layout.context.window, morphSource: morph)
            return true
        case "webpage:adHide":
            layout.premiumBoarding()
            return true
        case "webpage:spoiler":
            guard let layout = layout as? WPMediaLayout else { return false }
            return reveal(layout.parameters, parent: layout.parent)
        case "webpage:model":
            guard let layout = layout as? WPMediaLayout, let file = layout.media as? TelegramMediaFile else { return false }
            open(file, parent: layout.parent, parameters: layout.parameters, context: layout.context)
            return true
        case "webpage:save":
            guard let layout = layout as? WPMediaLayout, let file = layout.media as? TelegramMediaFile,
                  let parameters = layout.parameters as? ChatFileLayoutParameters, !parameters.isCopyProtected else { return false }
            saveToDownloadFolder(file, messageId: layout.parent.id, account: layout.context.account, window: layout.context.window)
            return true
        case "webpage:media":
            if let layout = layout as? WPMediaLayout {
                return webMedia(layout, morph: morph)
            }
            if let layout = layout as? WPArticleLayout {
                return article(layout)
            }
            return false
        default:
            let transfer = anchor.hasPrefix("webpage:transfer:")
            let videoTransfer = anchor.hasPrefix("webpage:videoTransfer:")
            let slot = anchor.split(separator: ":").last
            if videoTransfer, slot == "main", let layout = layout as? WPMediaLayout, let file = layout.media as? TelegramMediaFile {
                if !layout.isMediaClickable || layout.uniqueGift != nil {
                    return webMedia(layout, morph: morph)
                }
                return self.videoTransfer(file, parent: layout.parent, parameters: layout.parameters, context: layout.context)
            }
            guard transfer || videoTransfer || anchor.hasPrefix("webpage:media:"),
                  let index = slot.flatMap({ Int($0) }),
                  let layout = layout as? WPArticleLayout, let group = layout.groupLayout,
                  index >= 0, index < group.messages.count, index < layout.parameters.count,
                  let media = group.messages[index].media.first else { return false }
            let parent = layout.parent.withUpdatedGroupingKey(group.messages[index].groupingKey)
            if videoTransfer, let file = media as? TelegramMediaFile {
                return self.videoTransfer(file, parent: parent, parameters: layout.parameters[index], context: layout.context)
            }
            if transfer, let image = media as? TelegramMediaImage {
                switch status(image, parent: parent, context: layout.context) {
                case .Fetching?, .Paused?:
                    cancel(image, parent: parent, parameters: nil, context: layout.context)
                    return true
                default:
                    break
                }
            }
            return node(media, parent: parent, parameters: layout.parameters[index], context: layout.context)
        }
    }
}
