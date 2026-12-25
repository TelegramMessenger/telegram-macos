import Foundation; import ChatCore
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramMedia

import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

func storyAgentCaption(context: any AccountContextProtocol, target: Stories.PendingTarget, textState: ChatTextInputState, upload: @escaping (String) -> Void) {
    let peerId: PeerId
    switch target {
    case let .peer(id):
        peerId = id
    default:
        peerId = context.peerId
    }
    guard textState.messageTextEntities().isEmpty, !textState.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let rewrite = ChatAgentHooks.shared.transformInAccount?(context.peerId.toInt64(), peerId, .story, textState.inputText) else {
        upload(textState.inputText)
        return
    }
    _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: { text in
        upload(text)
    })
}

public struct StoryPostInput {
    public let mode: String
    public let author: PeerId?
    public let story: EngineStoryItem?
    public let count: Int
    public let peerRecord: (EnginePeer) -> LoomRecord
    public let updateAvatars: ([Peer]) -> Void
    public let showBoost: (PeerId, ChannelBoostStatus, MyBoostStatus?) -> Void
    public let repostMedia: () -> EngineStoryInputMedia?
    public let rewrite: (Stories.PendingTarget, String, Value, @escaping (String, [MessageTextEntity]) -> Void) -> Void
    public let prepare: (String, Value) -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError>
}

private func storySender(_ peer: EnginePeer) -> LoomRecord {
    ["id": .string(String(peer.id.toInt64())), "title": .string(peer._asPeer().displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id))]
}

public enum StoryPrivacyReason {
    case share(StoryContentItem)
    case upload(Media, EnginePeer)
    case create(StoryCreationSubmission)
    case settings(StoryContentItem)
}

public final class StoryPostMedia: LoomScreenLibrary {
    private let context: any AccountContextProtocol
    private let presentation: TelegramPresentationTheme
    private let reason: StoryPrivacyReason
    private weak var screen: LoomScreenController?
    private let request = MetaDisposable()
    private var emojiPopover: (any StoryEmojiPopoverHost)?
    private var source: (key: String, close: () -> Void)?

    public init(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason) {
        self.context = context
        self.presentation = presentation
        self.reason = reason
    }

    deinit { close() }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let preview = preview(), images = images(preview: preview)
        let item: StoryContentItem?
        switch reason {
        case let .settings(story), let .share(story): item = story
        default: item = nil
        }
        source = StoriesHooks.shared.storyPost?(context, StoryPostInput(mode: mode, author: item?.peerId, story: item?.storyItem, count: batchCaptions.count,
            peerRecord: storySender, updateAvatars: images.update, showBoost: { [weak self] id, stats, status in
                guard let self, let peer = images.peer(id), let screen = self.screen else { return }
                AppActions.perform(.featureShowBoostInfo, context, (bestWindow(context, screen), peer, stats, status, .story, nil))
            }, repostMedia: repostMedia, rewrite: rewrite, prepare: prepare))
        guard let source else { return }
        screen.environment = InputDataUIHooks.shared.loomEnvironment(presentation)
        (screen.images, screen.presentation) = (images, presentation)
        screen.state.merge([
            "session": .string(source.key), "mode": .string(mode),
            "batchCaptions": .list(batchCaptions.map(Value.string)),
            "previewAuthor": preview.map { .record(storySender($0.peer)) } ?? .null,
            "previewImage": .string(preview?.item == nil ? "" : LoomMediaImages.name("storyPrivacy")),
        ]) { $1 }
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onPublish = { [weak self] in self?.publish($0) }
    }

    public func close() {
        request.dispose()
        emojiPopover = nil
        source?.close()
        source = nil
    }

    private var mode: String {
        switch reason {
        case .create: return "create"
        case .share: return "share"
        case .upload: return "upload"
        case .settings: return "settings"
        }
    }

    private var batchCaptions: [String] {
        guard case let .create(submission) = reason else { return [] }
        return submission.captions.map(\.string)
    }

    private func images(preview: (peer: EnginePeer, item: LoomMediaImages.Item?)?) -> any LoomPeerAvatarSource {
        let media = LoomMediaImages()
        if let preview, let item = preview.item {
            media.update(["storyPrivacy": item])
        }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: media, placeholderFont: { size in
            size.width == 16 ? .avatar(5) : size.width == 25 ? .avatar(14) : .avatar(.text)
        })
        if let preview { avatars.update([preview.peer._asPeer()]) }
        return avatars
    }

    private func preview() -> (peer: EnginePeer, item: LoomMediaImages.Item?)? {
        let peer: EnginePeer
        let media: Media
        let storyId: Int32?
        switch reason {
        case let .share(story):
            guard let author = story.peer else { return nil }
            peer = author
            guard !story.storyItem.isForwardingDisabled || author.id == context.peerId else { return (peer, nil) }
            media = story.storyItem.media._asMedia()
            storyId = story.storyItem.id
        case let .upload(upload, author):
            peer = author
            media = upload
            storyId = nil
        default:
            return nil
        }
        let account = context.account
        let reference = PeerReference(peer._asPeer())
        if let image = media as? TelegramMediaImage {
            let imageReference: ImageMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: image) } } ?? .standalone(media: image)
            return (peer, .init(media: image, dimensions: image.representations.first?.dimensions.size, signal: { scale in
                chatMessagePhoto(account: account, imageReference: imageReference, toRepresentationSize: NSMakeSize(10000, 10000), scale: scale, autoFetchFullSize: true)
            }))
        }
        if let file = media as? TelegramMediaFile, file.isVideo {
            let fileReference: FileMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: file) } } ?? .standalone(media: file)
            return (peer, .init(media: file, dimensions: file.dimensions?.size, signal: { scale in
                chatMessageVideo(account: account, fileReference: fileReference, scale: scale)
            }))
        }
        return (peer, nil)
    }

    private func publish(_ value: Value) {
        guard let screen, case let .record(value) = value else { return }
        if value["emoji"]?.isTruthy == true, let view = screen.loomView { return showEmoji(view: view) }
        guard let title = value["title"]?.asString, let ids = value["ids"]?.asList else { return }
        let peers = Set(ids.compactMap { Int64($0.text).map { PeerId($0) } })
        let pick = LoomPeerPicker.present(window: bestWindow(context, screen), context: context, title: title, source: .contacts(settings: [.contacts, .remote, .excludeBots]), selectedPeerIds: peers, presentation: presentation)
        var replied = false
        request.set((pick |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] ids in
            replied = true
            screen?.handle("peoplePicked", [.list(ids.map { .string(String($0.toInt64())) })])
        }, completed: { [weak screen] in
            if !replied { screen?.handle("peoplePicked", [.null]) }
        }))
    }

    private func repostMedia() -> EngineStoryInputMedia? {
        switch reason {
        case let .share(story): return .existing(media: story.storyItem.media._asMedia())
        case let .upload(media, _): return uploadMedia(media)
        default: return nil
        }
    }

    private func rewrite(_ target: Stories.PendingTarget, _ text: String, _ entities: Value, _ send: @escaping (String, [MessageTextEntity]) -> Void) {
        let caption = ChatTextRecords.state(text, entities)
        storyAgentCaption(context: context, target: target, textState: caption) { send($0, caption.messageTextEntities()) }
    }

    private func prepare(_ text: String, _ entities: Value) -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError> {
        guard case let .create(submission) = reason else { return .single(nil) }
        let caption = ChatTextRecords.state(text, entities)
        let account = context.account
        return submission.render() |> mapToSignal { media -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError> in
            guard let media, media.count == submission.captions.count, !media.isEmpty else { return .single(nil) }
            return combineLatest(media.map { $0.prepareUpload(account: account) }) |> deliverOnMainQueue |> map { inputs in
                let prepared = inputs.compactMap { $0 }
                guard prepared.count == media.count else { return nil }
                return prepared.enumerated().map { index, input in
                    let source = index == 0 ? caption : submission.captions[index].textInputState()
                    let text = source.inputText
                    let existingEntities = source.messageTextEntities()
                    let mentions = generateTextEntities(text, enabledTypes: [.mention]).filter { mention in
                        StoryCaptionMention.isWholeUsername(in: text, range: mention.range)
                            && !existingEntities.contains { $0.range.overlaps(mention.range) }
                    }
                    return (input, media[index].mediaAreas, text, existingEntities + mentions)
                }
            }
        }
    }

    private func uploadMedia(_ media: Media) -> EngineStoryInputMedia? {
        if let image = media as? TelegramMediaImage, let representation = image.representations.last,
           let resource = representation.resource as? LocalFileReferenceMediaResource,
           let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
            return .image(dimensions: representation.dimensions, data: data, stickers: [])
        }
        if let file = media as? TelegramMediaFile {
            return .video(dimensions: file.dimensions ?? .init(.zero), duration: file.duration ?? 0,
                          resource: file.resource, firstFrameFile: nil, stickers: [], coverTime: nil)
        }
        return nil
    }

    private func showEmoji(view: LoomView) {
        guard let anchor = view.popoverAnchor(id: "emoji") else { return }
        guard let popover = emojiPopover ?? StoriesHooks.shared.makeStoryEmojiPopover(context, presentation) else { return }
        emojiPopover = popover
        popover.show(for: anchor) { [weak view] text in
            let editor = view?.firstTextInputResponder().flatMap(ChatInputTextView.owner(of:))
            (editor?.delegate as? InputEditingSession)?.insertText(text)
        }
    }
}
