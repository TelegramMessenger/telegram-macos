import InstantPageRendering
import Foundation
import ChatCore
import TelegramMedia
import DocumentXPC
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum ChatLoomDrawnRichActions {
    public static let fetchLimit = 64
    private static var fetches: [String: Disposable] = [:]
    private static var fetchOrder: [String] = []
    private static let openFile = MetaDisposable()

    public static func cancelStoredFetch(_ id: String) {
        fetches.removeValue(forKey: id)?.dispose()
    }

    public static func reveal(_ parameters: ChatMediaLayoutParameters?, parent: Message) -> Bool {
        guard let parameters, parameters.canReveal else { return false }
        parameters.revealMedia(parent)
        return true
    }

    public static func opensWebpageVideo(_ file: TelegramMediaFile, parent: Message) -> Bool {
        file.isVideo && !file.isAnimated && !isPending(parent) && parent.id.peerId.namespace != Namespaces.Peer.SecretChat
    }

    public static func isPending(_ parent: Message) -> Bool {
        parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed)
    }

    public static func status(_ media: Media, parent: Message, context: any AccountContextProtocol) -> MediaResourceStatus? {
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

    public static func node(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) -> Bool {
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
        let sensitive = ChatLoomDrawnWebpageMedia.isSensitive(parent, context: context)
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

    public static func report(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters?) {
        if let kind = EngineFeedMediaKind(media: media) {
            parameters?.feedInteraction?.reportFeedEvent?(parent.id, .openMedia(kind))
        }
    }

    public static func show(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters) {
        if (parent.isMediaSpoilered || parameters.forceSpoiler) && !parameters.isRevealed {
            parameters.revealMedia(parent)
        } else {
            report(media, parent: parent, parameters: parameters)
            parameters.showMedia(parent)
        }
    }

    public static func key(_ media: Media, parent: Message) -> String {
        "\(ChatLoomDrawnWebpage.messageToken(parent))/\(ChatLoomDrawnWebpage.mediaToken(media.id) ?? "m")"
    }

    public static func store(_ id: String, _ disposable: Disposable) {
        fetches.removeValue(forKey: id)?.dispose()
        fetchOrder.removeAll { $0 == id || fetches[$0] == nil }
        while fetches.count >= fetchLimit, !fetchOrder.isEmpty {
            fetches.removeValue(forKey: fetchOrder.removeFirst())?.dispose()
        }
        fetches[id] = disposable
        fetchOrder.append(id)
    }

    public static func fetch(_ media: Media, parent: Message, context: any AccountContextProtocol) {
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

    public static func cancel(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) {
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

    public static func open(_ media: TelegramMediaFile, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) {
        openFile.set(nil)
        open(media, parent: parent, parameters: parameters, context: context, delegate: nil, markdown: openFile)
    }

    static func open(_ media: TelegramMediaFile, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol,
                     delegate: ChatLoomHistoryModel?, markdown: MetaDisposable) {
        report(media, parent: parent, parameters: parameters)
        func preview() { ChatMediaUIHooks.shared.showQuickLookPreview(context, media, parent.chatStableId, delegate) }
        guard lockdownFileRule(media) == .allow else { return preview() }
        let ext = (media.fileName ?? "").pathWithSingleSlashes.pathExtension.lowercased()
        let documentFormat = DocumentFilePreview.format(extension: ext, mimeType: media.mimeType)
        let isMarkdown = documentFormat == "md" || documentFormat == "markdown"
        if documentFormat == nil && (media.isGraphicFile || media.isVideoFile) {
            parameters?.showMedia(parent)
        } else if #available(macOS 12.0, *), isMarkdown {
            let file = FileMediaReference.message(message: MessageReference(parent), media: media)
            markdown.set((markdownWebpage(context: context, file: file) |> deliverOnMainQueue).start(next: { result in
                guard let (webPage, fileURL) = result else { return }
                ChatNavigationHooks.shared.openBrowserTab(context, .instantView(url: fileURL.absoluteString, webPage: webPage, anchor: nil))
            }))
        } else {
            preview()
        }
    }

    public static func openVoice(_ parameters: ChatMediaVoiceLayoutParameters, parent: Message, context: any AccountContextProtocol) {
        if parent.autoclearTimeout != nil, parent.id.peerId.namespace != Namespaces.Peer.SecretChat {
            report(parameters.media, parent: parent, parameters: parameters)
            ChatDrawnRowsHooks.shared.showSingleTimeMedia(context, parent)
        } else if !parameters.toggleAudio(parent, resource: parameters.resource.id, context: context) {
            guard let file = parameters.media as? TelegramMediaFile else { return }
            let controller = parameters.audioController(for: parent, file: file, context: context)
            report(parameters.media, parent: parent, parameters: parameters)
            parameters.showPlayer(controller)
            controller.start()
        }
    }

    public static func openMusic(_ parameters: ChatMediaMusicLayoutParameters, parent: Message, context: any AccountContextProtocol) {
        if !parameters.toggleAudio(parent, resource: parameters.resource.id, context: context) {
            let controller = parameters.audioController(for: parent, file: parameters.file, context: context)
            report(parameters.media, parent: parent, parameters: parameters)
            parameters.showPlayer(controller)
            controller.start()
        }
    }

    public static func videoTransfer(_ file: TelegramMediaFile, parent: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) -> Bool {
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
