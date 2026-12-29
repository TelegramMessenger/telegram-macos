import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramMedia

let newsPreloadPostsLimit: Int = 20
private let newsPreloadHistoryLimit: Int = 20

private func newsPreloadImage(context: any AccountContextProtocol, reference: ImageMediaReference, size: CGSize) -> Signal<Never, NoError> {
    return chatMessagePhotoDatas(postbox: context.account.postbox, imageReference: reference, fullRepresentationSize: size, autoFetchFullSize: true)
    |> filter { $0.fullSizeComplete }
    |> take(1)
    |> ignoreValues
}

private func newsPreloadMedia(context: any AccountContextProtocol, post: NewsPost) -> Signal<Never, NoError> {
    guard let message = post.mediaMessage, let media = post.media else {
        return .complete()
    }
    if case let .image(image) = media {
        return newsPreloadImage(context: context, reference: .message(message: MessageReference(message._asMessage()), media: image), size: CGSize(width: 240, height: 240))
    }
    if case let .file(file) = media {
        if let cover = file.videoCover {
            return newsPreloadImage(context: context, reference: .message(message: MessageReference(message._asMessage()), media: cover), size: CGSize(width: 1280, height: 1280))
        }
        guard let representation = firstImageRepresentation(file.previewRepresentations) else {
            return .complete()
        }
        let reference = FileMediaReference.message(message: MessageReference(message._asMessage()), media: file)
        return fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(message.id.peerId), userContentType: MediaResourceUserContentType(file: file), reference: reference.resourceReference(representation.resource), statsCategory: .image)
        |> ignoreValues
        |> `catch` { _ -> Signal<Never, NoError> in
            return .complete()
        }
    }
    return .complete()
}

private func newsPreloadAvatar(context: any AccountContextProtocol, peer: EnginePeer) -> Signal<Never, NoError> {
    guard let representation = peer.smallProfileImage, let reference = PeerReference(peer._asPeer()) else {
        return .complete()
    }
    return fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(peer.id), userContentType: .avatar, reference: .avatar(peer: reference, resource: representation.resource), statsCategory: .image)
    |> ignoreValues
    |> `catch` { _ -> Signal<Never, NoError> in
        return .complete()
    }
}

private func newsSyncDisposables<Key: Hashable>(_ current: [Key: Disposable], keys: [Key], start: (Key) -> Disposable) -> [Key: Disposable] {
    let valid = Set(keys)
    var result: [Key: Disposable] = [:]
    for (key, disposable) in current {
        if valid.contains(key) {
            result[key] = disposable
        } else {
            disposable.dispose()
        }
    }
    for key in keys where result[key] == nil {
        result[key] = start(key)
    }
    return result
}

final class NewsContentPreloader {
    private let context: any AccountContextProtocol
    private var media: [EngineMessage.Id: Disposable] = [:]
    private var avatars: [EnginePeer.Id: Disposable] = [:]
    private var histories: [(peerId: EnginePeer.Id, disposable: Disposable)] = []

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func update(posts: [NewsPost]) {
        let context = self.context
        let postsById = Dictionary(posts.map { ($0.message.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        var peers: [EnginePeer.Id: EnginePeer] = [:]
        var peerIds: [EnginePeer.Id] = []
        for post in posts where peers[post.peer.id] == nil {
            peers[post.peer.id] = post.peer
            peerIds.append(post.peer.id)
        }
        let mediaIds = posts.filter { $0.media != nil }.map { $0.message.id }

        media = newsSyncDisposables(media, keys: mediaIds, start: { id in
            return newsPreloadMedia(context: context, post: postsById[id]!).startStrict()
        })
        avatars = newsSyncDisposables(avatars, keys: peerIds, start: { id in
            return newsPreloadAvatar(context: context, peer: peers[id]!).startStrict()
        })
    }

    func addHistory(peerIds: [EnginePeer.Id]) {
        for peerId in peerIds where !histories.contains(where: { $0.peerId == peerId }) {
            histories.append((peerId: peerId, disposable: context.account.addAdditionalPreloadHistoryPeerId(peerId: peerId)))
        }
        while histories.count > newsPreloadHistoryLimit {
            histories.removeFirst().disposable.dispose()
        }
    }

    func clearHistory() {
        for history in histories {
            history.disposable.dispose()
        }
        histories.removeAll()
    }

    deinit {
        for (_, disposable) in media {
            disposable.dispose()
        }
        for (_, disposable) in avatars {
            disposable.dispose()
        }
        clearHistory()
    }
}
