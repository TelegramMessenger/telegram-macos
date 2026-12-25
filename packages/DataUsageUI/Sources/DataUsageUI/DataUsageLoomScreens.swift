import ChatModeTypes
import MessageTypes
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

public enum DataUsageLoomScreens {
    public static func storageUsageHost(_ context: any AccountContextProtocol) -> (
        scope: (LoomCall) -> (sessionKey: ObjectIdentifier, peerId: PeerId?, parentKey: ObjectIdentifier?, tag: String?)?,
        appearanceHash: () -> Signal<Int, NoError>,
        savedAvatar: (PeerId) -> String,
        clearWidgetStorage: (PeerId?) -> Void,
        openPeerStorage: (PeerId, ObjectIdentifier) -> Void,
        scrollTop: (LoomCall) -> Void,
        refreshed: (LoomCall, Bool) -> Void,
        configureOuter: (LoomCall) -> Void,
        mediaLayout: (Message, String) -> (spoiler: Bool, sensitive: Bool, hasSpoiler: Bool),
        syncMedia: (LoomCall, String, [(key: String, thumbKey: String, message: Message, name: String, hasArt: Bool)]) -> Void,
        previewMedia: (LoomCall, Message, String) -> Void,
        startAudio: (Message, TelegramMediaFile, String) -> Void,
        showInChat: (Message) -> Void
    ) {
        (
            scope: { call in
                guard let scope = (call.host() as StorageUsageScope?) ?? (call.host() as StorageUsagePager?)?.scope else { return nil }
                return (scope.sessionKey, scope.peerId, scope.parentKey, scope.tag)
            },
            appearanceHash: { appearanceSignal |> map { ObjectIdentifier($0.presentation).hashValue } },
            savedAvatar: { LoomPeerAvatars.savedLookName($0, accountPeerId: context.peerId) },
            clearWidgetStorage: { AppActions.perform(.dataUsageClearWidgetStorage, context, $0) },
            openPeerStorage: { id, parentKey in
                LoomScreens.open("storage.usage", context: context, native: ["peerId": id, "parentSessionKey": parentKey], presentation: .push)
            },
            scrollTop: { $0.ownerScreen?.pageScrollToTop(animated: true, completion: { _ in }) },
            refreshed: { _ = $0.ownerScreen?.handle("refreshed", [.bool($1)]) },
            configureOuter: { $0.ownerScreen?.scrollElasticity = .none },
            mediaLayout: { message, tag in
                guard tag == "media" else { return (false, false, false) }
                let layout = MediaGridItem(message: message, context: context)
                let hasSpoiler = layout.fileMedia != nil || layout.imageMedia.flatMap { largestImageRepresentation($0.media.representations) } != nil
                return (layout.isSpoiler, layout.isSensitive, hasSpoiler)
            },
            syncMedia: { call, _, items in
                (call.host() as StorageUsageMediaBridge?)?.sync(items)
            },
            previewMedia: { call, message, tag in
                let gallery = call.ownerScreen?.interactionContent { ($0.base as? ChatHistoryEntryId).flatMap { if case let .message(m) = $0 { return "art.\(LoomMediaImages.key(m.id))" }; return nil } }
                let file = message.anyMedia as? TelegramMediaFile
                if tag == "media" || (tag == "files" && file?.isGraphicFile == true) { context.openGallery(.message(message), from: gallery) }
                else if tag == "files", let file { context.openGallery(.file(file, message), from: gallery) }
            },
            startAudio: { message, file, _ in
                let track = file.isVoice ? (L.storageUsage.mediaVoice, message.author?.displayTitle ?? "") : file.isInstantVideo ? (L.storageUsage.mediaVideoMessage, message.author?.displayTitle ?? "") : file.musicText
                APController.playOrToggle(message, in: context) {
                    APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: file.resource, name: track.0, performer: track.1, duration: file.duration, id: APEntryId.message(message)), streamable: true, volume: FastSettings.volumeRate)
                }?.start()
            },
            showInChat: { message in
                guard let peer = message.peers[message.id.peerId] else { return }
                if peerIsChannelForum(peer), let threadId = message.threadId { AppActions.perform(.chatOpenTopic, context, (message.id.peerId, threadId, nil)) }
                else { context.pushChat(message.id.peerId, focus: .init(messageId: message.id)) }
            }
        )
    }
}
