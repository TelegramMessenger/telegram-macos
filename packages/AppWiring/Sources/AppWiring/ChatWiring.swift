import AppAnalytics
import AvatarEditorUI
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import ImageCanvasUI
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import PeerModerationUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils
import WebAppUI

extension AppHooks {
    static func connectChatPages() {
        var loadingPhotos = Set<EngineMedia.Id>()
        ChatNavigationHooks.openPhotoEditor = { context, image in
            guard loadingPhotos.insert(image.imageId).inserted else { return }
            openSuggestedPhotoEditor(context: context, image: image) { loadingPhotos.remove(image.imageId) }
        }
        var loadingReports = Set<Data>()
        ChatNavigationHooks.reportSponsoredAd = { context, opaqueId, removeAd in
            guard loadingReports.insert(opaqueId).inserted else { return }
            let report = reportAd(context: context, window: { context.window }, opaqueId: opaqueId, accepted: removeAd)
            _ = pendingToast(report |> afterDisposed { loadingReports.remove(opaqueId) }, for: context.window).startStandalone()
        }
        ChatNavigationHooks.openBrowserTab = { BrowserStateContext.get($0).open(tab: $1, analyticsContext: $2) }
        ChatNavigationHooks.setPeerPhoto = setPeerPhotoFromPanel
        ChatNavigationHooks.editImage = editImage
    }

    static func connectModeration() {
        PeerModerationHooks.makeTagPreviewItem = { width, context, participant, tag, previewMessage, presentation, getGradientOffsetRect in
            let peer = participant.peer._asPeer()
            let groupPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
            let groupPeer = TelegramGroup(id: groupPeerId, title: "", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)

            let chatInteraction = ChatInteraction(chatLocation: .peer(groupPeerId), context: context, isLogInteraction: true, disableSelectAbility: true)
            chatInteraction.inheritedAnalyticsContext = Analytics.shared.unresolvedContext()
            chatInteraction.isMemberTagPreview = true
            chatInteraction.getGradientOffsetRect = getGradientOffsetRect

            let fromUser = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(peer.id.id._internalGetInt64Value() % 7 * 100)), accessHash: nil, firstName: peer.compactDisplayTitle, lastName: "", username: nil, phone: nil, photo: peer.profileImageRepresentations, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: peer.emojiStatus, usernames: [], storiesHidden: nil, nameColor: peer.nameColor, backgroundEmojiId: peer.backgroundEmojiId, profileColor: peer.profileColor, profileBackgroundEmojiId: peer.profileBackgroundEmojiId, subscriberCount: nil, verificationIconFileId: nil)

            let rank = tag.isEmpty ? nil : tag
            let badgeType: AdminBadgeType = switch participant.participant {
            case .creator: .owner
            case let .member(_, _, admin, _, _, _): admin == nil ? .none : .admin
            }
            let message = EngineRawMessage(stableId: 0, stableVersion: 0, id: EngineMessage.Id(peerId: groupPeerId, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser, text: previewMessage, attributes: [], media: [], peers: EngineSimpleDictionary([fromUser.id: fromUser, groupPeerId: groupPeer]), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

            let entry: ChatHistoryEntry = .MessageEntry(message, EngineMessage.Index(message), true, presentation.bubbled ? .bubble : .list, .Full(rank: rank, rankType: rank != nil ? badgeType : .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))

            return ChatMessagePreview.makeRow(CGSize(width: width + 40, height: 0), entry: entry, interaction: chatInteraction, presentation: presentation)
        }
    }
}

public func avatarPhotoResource(_ path: String) -> EngineMediaResource {
    EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: .min ... .max)))
}

public func uploadAvatarPhoto(context: any AccountContextProtocol, peerId: EnginePeer.Id?, path: String) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
    let resource = avatarPhotoResource(path)
    let sizes: (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> = { mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1) }
    if let peerId {
        return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: resource), mapResourceToAvatarSizes: sizes)
    }
    return context.engine.accountData.updateAccountPhoto(resource: resource, videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: sizes)
}

private func editAvatar(context: any AccountContextProtocol, peerId: EnginePeer.Id?, path: String, image: ImageDecodeImage?) {
    let upload = MetaDisposable()
    func apply(_ signal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>) {
        upload.set((signal |> deliverOnMainQueue).start(next: { result in
            if peerId == nil, case .complete = result {
                LoomAppUI.toast(L.chatService.suggestSuccess, for: context.window)
            }
        }, error: { _ in
            LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
        }, completed: {
            if let peerId { resetPeerPhotos(account: context.account.id, peerId: peerId) }
        }))
    }
    if let image {
        _ = (putToTemp(image: image, compress: true) |> deliverOnMainQueue).start(next: { path in
            let url = URL(fileURLWithPath: path)
            isolatedEditorImage(contentsOf: url) { image in
                guard let image else { return }
                LoomScreens.open("avatar.editimage", context: context, state: ["avatar": true, "doneString": .string(L.modal.`set`)], native: ["url": url, "image": image], style: .alert) { result in
                    if let path = result.fileURL?.path { apply(uploadAvatarPhoto(context: context, peerId: peerId, path: path)) }
                }
            }
        })
    } else {
        selectVideoAvatar(context: context, path: path, localize: "", signal: { state in
            apply(state |> castError(UploadPeerPhotoError.self) |> mapToSignal { state in
                switch state {
                case .error: return .fail(.generic)
                case .start, .progress: return .never()
                case let .complete(thumb, video, keyFrame):
                    let peers = context.engine.peers
                    func temporary(_ path: String) -> EngineMediaResource {
                        EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: .min ... .max), isUniquelyReferencedTemporaryFile: true))
                    }
                    return peers.updatePeerPhoto(
                        peerId: peerId ?? context.peerId,
                        photo: peers.uploadedPeerPhoto(resource: temporary(thumb)),
                        video: peers.uploadedPeerVideo(resource: temporary(video)) |> map(Optional.init),
                        videoStartTimestamp: keyFrame,
                        mapResourceToAvatarSizes: { mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1) }
                    )
                }
            })
        })
    }
}

private func openSuggestedPhotoEditor(context: any AccountContextProtocol, image: TelegramMediaImage, finished: @escaping () -> Void) {
    let video = image.videoRepresentations.last
    let resource = video?.resource ?? image.representationForDisplayAtSize(.init(640, 640))?.resource
    let data = resource.map { context.engine.resources.data(resource: EngineMediaResource($0)) } ?? .complete()
    let progress = LoomSpinnerBinding.current
    let ready = data |> filter(\.isComplete) |> take(1) |> deliverOnMainQueue |> afterDisposed(finished)
    let download = withLoomSpinner(ready, progress: progress, window: context.window, delay: LoomSpinnerBinding.control).start(next: { data in
        let ext = video == nil ? ".jpeg" : ".mp4"
        guard let path = EngineMediaBoxContent.temporaryCopy(path: data.storagePath, fileName: data.storagePath.nsstring.lastPathComponent + ext) else { return }
        if video != nil {
            editAvatar(context: context, peerId: nil, path: path, image: nil)
        } else {
            ImageDecodeClient.synchronousQueue.async {
                guard let image = isolatedCGImage(contentsOf: URL(fileURLWithPath: path)) else { return }
                Queue.mainQueue().async { editAvatar(context: context, peerId: nil, path: path, image: image) }
            }
        }
    })
    progress?.bind(download)
}

private func setPeerPhotoFromPanel(context: any AccountContextProtocol, peerId: EnginePeer.Id) {
    FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + FeatureFilePanelsHooks.videoExts, allowMultiple: false, for: context.window, completion: { paths in
        guard let path = paths?.first else { return }
        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
            editAvatar(context: context, peerId: peerId, path: path, image: image)
        }
    })
}

private func editImage(
    context: any AccountContextProtocol,
    url: URL,
    defaultData: OpaqueEditedImageData?,
    analyticsContext: AnalyticsContext,
    cancelled: @escaping () -> Void,
    dismissed: @escaping () -> Void
) -> Signal<(URL, OpaqueEditedImageData?), NoError> {
    let decoded = Signal<ImageDecodeImage?, NoError> { subscriber in
        subscriber.putNext(isolatedCGImage(contentsOf: url))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue
    return decoded |> mapToSignal { image -> Signal<(URL, OpaqueEditedImageData?), NoError> in
        guard let image else {
            dismissed()
            return .complete()
        }
        return Signal { subscriber in
            let active = Atomic(value: true)
            let presentation = analyticsContext.beginPresentation()
            let edits = Atomic<(any Equatable)?>(value: nil)
            let opened = LoomScreens.open("avatar.editimage", context: context, native: ["url": url, "image": image,
                "data": defaultData?.unwrap(as: EditedImageData.self) as Any, "analyticsContext": analyticsContext, "edits": edits], style: .alert, onClose: {
                dismissed()
                if active.swap(false) { subscriber.putCompletion() }
            }) { result in
                if result == "cancelled" { cancelled() }
                guard let resultUrl = result.fileURL, active.swap(false) else { return }
                subscriber.putNext((resultUrl, edits.swap(nil).map { OpaqueEditedImageData($0) }))
                subscriber.putCompletion()
            }
            guard let controller = opened as? LoomScreenModal else {
                presentation.end()
                dismissed()
                subscriber.putCompletion()
                return EmptyDisposable
            }
            controller.adoptAnalyticsPresentation(analyticsContext, presentation: presentation, onDeinit: dismissed)
            return ActionDisposable { _ = active.swap(false) }
        }
    }
}
