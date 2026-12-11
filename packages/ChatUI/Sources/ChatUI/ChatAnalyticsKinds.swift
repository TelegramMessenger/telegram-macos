import Cocoa
import Postbox
import TelegramCore
import FilePanelHooks
import InputDataUI
import TelegramMediaUtils
import TelegramUtils
import AppAnalytics

func chatAnalyticsEnqueueResult(_ ids: [MessageId?]) -> AnalyticsFlows.ChatMediaCompose.SubmissionResult? {
    guard !ids.isEmpty else { return nil }
    if ids.allSatisfy({ $0 != nil }) { return .accepted }
    return ids.contains(where: { $0 != nil }) ? .partiallyAccepted : .rejected
}

func chatAnalyticsMessageKind(_ media: Media?) -> AnalyticsValues.MessageKind {
    guard let media else {
        return .text
    }
    if media is TelegramMediaImage {
        return .photo
    }
    if let file = media as? TelegramMediaFile {
        if file.isInstantVideo {
            return .videoMessage
        }
        if file.isVoice {
            return .voice
        }
        if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
            return .sticker
        }
        if file.isAnimated {
            return .gif
        }
        if file.isVideo {
            return .video
        }
        if file.isMusic {
            return .music
        }
        return .file
    }
    if let map = media as? TelegramMediaMap {
        return map.liveBroadcastingTimeout != nil ? .liveLocation : .location
    }
    if media is TelegramMediaPoll {
        return .poll
    }
    if media is TelegramMediaTodo {
        return .checklist
    }
    if media is TelegramMediaContact {
        return .contact
    }
    if media is TelegramMediaDice {
        return .dice
    }
    return .text
}

func chatAnalyticsMessageKind(_ containers: [MediaSenderContainer]) -> AnalyticsValues.MessageKind {
    guard let container = containers.first else {
        return .text
    }
    if container is VoiceSenderContainer {
        return .voice
    }
    if container is VideoMessageSenderContainer {
        return .videoMessage
    }
    if container.isFile || container is ArchiverSenderContainer {
        return .file
    }
    let ext = (container.path as NSString).pathExtension.lowercased()
    if FeatureFilePanelsHooks.photoExts.contains(ext) {
        return .photo
    }
    if FeatureFilePanelsHooks.videoExts.contains(ext) {
        return .video
    }
    return .file
}

func chatAnalyticsMessageKind(_ result: ChatContextResult) -> AnalyticsValues.MessageKind {
    switch result {
    case let .internalReference(reference):
        if let file = reference.file {
            return chatAnalyticsMessageKind(file)
        }
        if reference.image != nil {
            return .photo
        }
    case .externalReference:
        break
    }
    switch result.message {
    case let .mapLocation(media, _):
        return chatAnalyticsMessageKind(media)
    case let .contact(media, _):
        return chatAnalyticsMessageKind(media)
    default:
        break
    }
    switch result.type {
    case "gif":
        return .gif
    case "photo":
        return .photo
    case "video":
        return .video
    case "audio":
        return .music
    case "voice":
        return .voice
    case "sticker":
        return .sticker
    case "file", "document":
        return .file
    default:
        return .text
    }
}

func chatAnalyticsReact(_ value: MessageReaction.Reaction, message: Message, isTags: Bool, via: AnalyticsValues.Via) {
    if isTags {
        return
    }
    let kind: AnalyticsEvents.ChatMessageReactReactionKind
    switch value {
    case .builtin:
        kind = .emoji
    case .custom:
        kind = .customEmoji
    case .stars:
        kind = .paid
    }
    if value != .stars, message.effectiveReactions(isTags: false)?.contains(where: { $0.value == value && $0.chosenOrder != nil }) == true {
        return
    }
    Analytics.shared.send(AnalyticsEvents.chatMessageReact(reactionKind: kind, via: via))
}
