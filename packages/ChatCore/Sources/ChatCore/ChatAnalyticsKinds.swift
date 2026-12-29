import TelegramCore
import TelegramMedia
import TelegramUtils
import AppAnalytics

public func chatAnalyticsEnqueueResult(_ ids: [EngineMessage.Id?]) -> AnalyticsFlows.ChatMediaCompose.SubmissionResult? {
    guard !ids.isEmpty else { return nil }
    if ids.allSatisfy({ $0 != nil }) { return .accepted }
    return ids.contains(where: { $0 != nil }) ? .partiallyAccepted : .rejected
}

public func chatAnalyticsMessageKind(_ media: EngineMedia?) -> AnalyticsValues.MessageKind {
    switch media {
    case .image?:
        return .photo
    case let .file(file)?:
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
    case let .geo(map)?:
        return map.liveBroadcastingTimeout != nil ? .liveLocation : .location
    case .poll?:
        return .poll
    case .todo?:
        return .checklist
    case .contact?:
        return .contact
    case .dice?:
        return .dice
    default:
        return .text
    }
}

public func chatAnalyticsMessageKind(_ result: ChatContextResult) -> AnalyticsValues.MessageKind {
    switch result {
    case let .internalReference(reference):
        if let file = reference.file {
            return chatAnalyticsMessageKind(.file(file))
        }
        if reference.image != nil {
            return .photo
        }
    case .externalReference:
        break
    }
    switch result.message {
    case let .mapLocation(media, _):
        return chatAnalyticsMessageKind(.geo(media))
    case let .contact(media, _):
        return chatAnalyticsMessageKind(.contact(media))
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

public func chatAnalyticsReact(_ value: MessageReaction.Reaction, message: EngineMessage, isTags: Bool, via: AnalyticsValues.Via) {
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
