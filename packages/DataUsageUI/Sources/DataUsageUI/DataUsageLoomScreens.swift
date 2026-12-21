import AppAnalytics
import ChatModeTypes
import Foundation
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
                guard let scope: StorageUsageScope = call.ownerScreen?.hostObject("storageUsageScope") else { return nil }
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
                (call.ownerScreen?.hostObject("storageMediaBridge") as StorageUsageMediaBridge?)?.sync(items)
            },
            previewMedia: { call, message, tag in
                let gallery = call.ownerScreen?.interactionContent { ($0.base as? ChatHistoryEntryId).flatMap { if case let .message(m) = $0 { return "art.\(LoomMediaImages.key(m.id))" }; return nil } }
                if tag == "media" { AppActions.perform(.dataUsageShowChatGallery, context, (message, gallery)) }
                else if tag == "files", let file = message.anyMedia as? TelegramMediaFile {
                    if file.isGraphicFile { AppActions.perform(.dataUsageShowChatGallery, context, (message, gallery)) }
                    else { AppActions.perform(.dataUsageShowQuickLookPreview, context, (file, .message(message), gallery)) }
                }
            },
            startAudio: { message, file, _ in
                let track = file.isVoice ? (L.storageUsage.mediaVoice, message.author?.displayTitle ?? "") : file.isInstantVideo ? (L.storageUsage.mediaVideoMessage, message.author?.displayTitle ?? "") : file.musicText
                DataUsageHooks.shared.playOrToggleAudio(context, message, file, track.0, track.1)
            },
            showInChat: { message in
                guard let peer = message.peers[message.id.peerId] else { return }
                if peerIsChannelForum(peer), let threadId = message.threadId { AppActions.perform(.dataUsageOpenForum, context, (message.id.peerId, true, threadId)) }
                else { AppActions.perform(.dataUsageOpenMessage, context, message.id) }
            }
        )
    }

    public static func register() {
        LoomScreenRegistry.register("settings.data_storage", bundle: .module)
        LoomScreenRegistry.registerScreen("storage.usage", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let peerId: PeerId? = arguments.native("peerId")
            let parentKey: ObjectIdentifier? = arguments.native("parentSessionKey")
            let pager = StorageUsagePager(context: context)
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(.title) })
            let meta: [String: Value] = peerId != nil ? ["analytics": .string(AnalyticsScreen.settingsStorageUsageChat.rawValue)] : [:]
            return LoomScreenConfiguration(media: pager.media, images: avatars, meta: meta, configure: { host in
                guard let screen = host as? LoomScreenController else { return }
                pager.outer = screen
                _ = screen.hostObject("storageUsageScope") { StorageUsageScope(sessionKey: ObjectIdentifier(screen), peerId: peerId, parentKey: parentKey) }
                _ = screen.hostObject("storageUsagePager") { pager }
            })
        }
        LoomScreenRegistry.register("settings.network_usage", bundle: .module)
        LoomScreenRegistry.register("settings.transcription", bundle: .module)
        LoomScreenRegistry.register("settings.transcription.info", bundle: .module)
        LoomScreenRegistry.registerScreen("storage.chats", bundle: .module, requiresAccount: true) { _, arguments in
            guard let sessionKey = arguments.native("sessionKey", as: ObjectIdentifier.self) else { return nil }
            return LoomScreenConfiguration(configure: {
                _ = ($0 as? LoomScreenController)?.hostObject("storageUsageScope") { StorageUsageScope(sessionKey: sessionKey) }
            })
        }
        LoomScreenRegistry.registerScreen("storage.medialist", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let sessionKey = arguments.native("sessionKey", as: ObjectIdentifier.self),
                  let tag = arguments.native("tag", as: String.self) else { return nil }
            let bridge = StorageUsageMediaBridge(context: context, tag: tag)
            return LoomScreenConfiguration(state: ["tab": .string(tag)], layers: bridge.layer, images: bridge.images, configure: { host in
                guard let screen = host as? LoomScreenController else { return }
                _ = screen.hostObject("storageUsageScope") { StorageUsageScope(sessionKey: sessionKey, tag: tag) }
                _ = screen.hostObject("storageMediaBridge") { bridge }
            })
        }
        LoomScreenRegistry.register("storage.exceptions", bundle: .module)
        LoomScreenRegistry.register("settings.auto_download", bundle: .module)
    }
}
