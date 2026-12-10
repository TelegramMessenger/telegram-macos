import Foundation
import InputDataUI
import Localization
import Postbox
import TelegramCore
import TelegramMediaImages
import TelegramUtils

public enum StatsPostItem: Equatable {
    public static func == (lhs: StatsPostItem, rhs: StatsPostItem) -> Bool {
        switch lhs {
        case let .message(lhsMessage, _):
            if case let .message(rhsMessage, _) = rhs {
                return lhsMessage.id == rhsMessage.id
            } else {
                return false
            }
        case let .story(lhsStory, _, _):
            if case let .story(rhsStory, _, _) = rhs, lhsStory == rhsStory {
                return true
            } else {
                return false
            }
        }
    }

    case message(Message, ChannelStatsPostInteractions)
    case story(EngineStoryItem, PeerEquatable, ChannelStatsPostInteractions)

    public var isStory: Bool {
        if case .story = self {
            return true
        } else {
            return false
        }
    }

    public var isLiveStream: Bool {
        if case let .story(story, _, _) = self {
            return story.isLiveStream
        } else {
            return false
        }
    }

    public var timestamp: Int32 {
        switch self {
        case let .message(message, _):
            return message.timestamp
        case let .story(story, _, _):
            return story.timestamp
        }
    }

    public var identifier: String {
        switch self {
        case let .message(message, _):
            return _id_message(message.id)
        case let .story(story, _, _):
            return _id_story(story)
        }
    }

    public var views: Int {
        switch self {
        case let .message(message, interactions):
            return Int(max(message.statsChannelViewsCount ?? 0, interactions.views))
        case let .story(story, _, interactions):
            return Int(max(story.views?.seenCount ?? 0, Int(interactions.views)))
        }
    }
    public var shares: Int {
        switch self {
        case let .message(_, interactions):
            return Int(interactions.forwards)
        case let .story(_, _, interactions):
            return Int(interactions.forwards)
        }
    }
    public var likes: Int {
        switch self {
        case let .message(_, interactions):
            return Int(interactions.reactions)
        case let .story(_, _, interactions):
            return Int(interactions.reactions)
        }
    }

    public var imageReference: ImageMediaReference? {
        if let image = self.image {
            switch self {
            case let .message(message, _):
                return ImageMediaReference.message(message: MessageReference(message), media: image)
            case let .story(story, peer, _):
                if let peerReference = PeerReference(peer.peer) {
                    return ImageMediaReference.story(peer: peerReference, id: story.id, media: image)
                }
            }
        }
        return nil
    }

    public var image: TelegramMediaImage? {
        switch self {
        case let .message(message, _):
            for media in message.media {
                if let image = media as? TelegramMediaImage {
                    return image
                } else if let file = media as? TelegramMediaFile {
                    if file.isVideo && !file.isInstantVideo {
                        let iconImageRepresentation:TelegramMediaImageRepresentation? = firstImageRepresentation(file.previewRepresentations)
                        if let iconImageRepresentation = iconImageRepresentation {
                            return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [iconImageRepresentation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        }
                    }
                } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                    if let image = content.image {
                        return image
                    } else if let file = content.file {
                        if file.isVideo && !file.isInstantVideo {
                            let iconImageRepresentation:TelegramMediaImageRepresentation? = firstImageRepresentation(file.previewRepresentations)
                            if let iconImageRepresentation = iconImageRepresentation {
                                return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [iconImageRepresentation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                            }
                        }
                    }
                }
            }
        case let .story(story, _, _):
            if let image = story.media._asMedia() as? TelegramMediaImage {
                return image
            } else if let file = story.media._asMedia() as? TelegramMediaFile {
                if file.isVideo && !file.isInstantVideo {
                    let iconImageRepresentation:TelegramMediaImageRepresentation? = firstImageRepresentation(file.previewRepresentations)
                    if let iconImageRepresentation = iconImageRepresentation {
                        return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [iconImageRepresentation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                    }
                }
            }
        }
        return nil
    }

    public var title: String {
        switch self {
        case let .message(message, _):
            return StatisticsBoostHooks.shared.pullMessageText(message)
        case .story:
            return L.stats.storyTitle
        }
    }
}

private func _id_message(_ messageId: MessageId) -> String {
    return "_id_message_\(messageId)"
}
private func _id_story(_ story: EngineStoryItem) -> String {
    return "_id_story\(story.id)"
}

extension Message {
    var statsChannelViewsCount: Int32? {
        for attribute in self.attributes {
            if let attribute = attribute as? ViewCountMessageAttribute {
                return Int32(attribute.count)
            }
        }
        return nil
    }
}
