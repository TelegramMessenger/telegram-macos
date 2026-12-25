import Foundation
import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TelegramMediaImages

public enum MessageTextMediaViewType {
    case emoji
    case text
}

public func pullText(from message:Message, mediaViewType: MessageTextMediaViewType = .emoji, messagesCount: Int = 1, notifications: Bool = false, innerSubject: EngineMessageReplyInnerSubject? = nil, showsSpoilers: Bool = false) -> (string: NSString, justSpoiled: String) {
    let pulled = pullTextComponents(from: message, mediaViewType: mediaViewType, messagesCount: messagesCount, notifications: notifications, innerSubject: innerSubject, showsSpoilers: showsSpoilers)
    return (string: pulled.text.nsstring, justSpoiled: pulled.justSpoiled)
}

func listPreview(_ media: Media?, innerSubject: EngineMessageReplyInnerSubject?) -> (label: String, text: String, entities: [MessageTextEntity])? {
    if let poll = media as? TelegramMediaPoll {
        if case let .pollOption(id) = innerSubject, let option = poll.options.first(where: { $0.opaqueIdentifier == id }) {
            return ("📊 ", option.text, option.entities)
        }
        return ("📊 ", poll.text, poll.textEntities)
    }
    guard let todo = media as? TelegramMediaTodo else { return nil }
    if case let .todoItem(id) = innerSubject, let item = todo.items.first(where: { $0.id == id }) {
        return (todo.completions.contains { $0.id == id } ? "✅ " : "☑️ ", item.text, item.entities)
    }
    return ("☑️ ", todo.text, todo.textEntities)
}

func pullTextComponents(from message: Message, mediaViewType: MessageTextMediaViewType = .emoji, messagesCount: Int = 1, notifications: Bool = false, innerSubject: EngineMessageReplyInnerSubject? = nil, showsSpoilers: Bool = false) -> (text: String, justSpoiled: String) {
    var messageText = message.text
    if messageText.isEmpty {
        if message.textEntities?.entities.isEmpty == false {
            return (text: "", justSpoiled: "")
        }
        if let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
            messageText = instantPagePreviewText(rich.instantPage, concealSpoilers: !showsSpoilers)
        }
    }

    for attr in message.attributes where !showsSpoilers {
        if let attr = attr as? TextEntitiesMessageAttribute {
            for entity in attr.entities {
                switch entity.type {
                case .Spoiler:
                    messageText = messageText.spoiler(NSMakeRange(entity.range.lowerBound, entity.range.upperBound - entity.range.lowerBound))
                default:
                    break
                }
            }
        }
    }
    
    
    if !showsSpoilers, message.id.peerId == servicePeerId || message.id.peerId == verifyCodePeerId, message.id.namespace == Namespaces.Message.Cloud {
        for range in loginCodeRanges(in: messageText) {
            messageText = messageText.spoiler(range)
        }
    }
    
    let justSpoiled = messageText
    
    for media in message.media {
        switch media {
        case let image as TelegramMediaImage:
            
            if message.id.peerId.namespace == Namespaces.Peer.CloudUser, let timer = message.autoremoveAttribute, timer.timeout < 60 {
                messageText = L.chatList.serviceDestructingPhoto
            } else {
                if !message.text.isEmpty {
                    if mediaViewType == .emoji {
                        messageText = ("🖼 " + messageText)
                    }
                } else if messagesCount == 1, image.video != nil {
                    messageText = L.chatList.livePhoto
                } else {
                    messageText = L.chat.listPhoto1(messagesCount)
                }
            }
        case let dice as TelegramMediaDice:
            messageText = dice.emoji
        case _ as TelegramMediaGiveaway:
            if let forwardInfo = message.forwardInfo, let author = forwardInfo.author {
                messageText = L.message.giveawayStartedOther(author.displayTitle)
            } else {
                messageText = L.message.giveawayStarted
            }
        case let media as TelegramMediaPaidContent:
            if message.text.isEmpty {
                let hasVideo = media.extendedMedia.contains {
                    switch $0 {
                    case let .full(media):
                        return media is TelegramMediaFile
                    case let .preview(_, _, videoDuration):
                        return videoDuration != nil
                    }
                }
                if hasVideo {
                    messageText = L.chat.listVideo1(media.extendedMedia.count)
                } else {
                    messageText = L.chat.listPhoto1(media.extendedMedia.count)
                }
            }
        case _ as TelegramMediaGiveawayResults:
            messageText = L.message.giveawayResult
        case let fileMedia as TelegramMediaFile:
            if fileMedia.probablySticker {
                messageText = L.chat.listSticker(fileMedia.stickerText?.normalizedEmoji ?? "")
            } else if fileMedia.isVoice {
                if !message.text.isEmpty {
                    messageText = ("🎤" + " " + messageText)
                } else {
                    messageText = L.chat.listVoice
                }
            } else if fileMedia.isInstantVideo {
                messageText = L.chat.listInstantVideo
            } else if fileMedia.isVideo {
                
                if message.id.peerId.namespace == Namespaces.Peer.CloudUser, let timer = message.autoremoveAttribute, timer.timeout < 60 {
                    messageText = L.chatList.serviceDestructingVideo
                } else {
                    if fileMedia.isAnimated {
                        if !messageText.isEmpty {
                             messageText = (L.chat.listGIF + ", " + messageText)
                        } else {
                            messageText = L.chat.listGIF
                        }
                    } else {
                        if !message.text.isEmpty {
                            if mediaViewType == .emoji {
                                messageText = ("📹 " + messageText)
                            }
                        } else {
                            messageText = L.chat.listVideo1(messagesCount)
                        }
                    }
                }
            } else if fileMedia.isMusic {
                var tags: [String] = []
                for case let .Audio(_, _, title, performer, _) in fileMedia.attributes {
                    tags = [title, performer].compactMap { $0 }.filter { !$0.allSatisfy(\.isWhitespace) }
                    break
                }
                messageText = "🎵 " + (tags.isEmpty ? fileMedia.fileName ?? "" : tags.joined(separator: " - "))
            } else if message.text.isEmpty {
                messageText = fileMedia.fileName ?? "File"
            } else if mediaViewType == .emoji {
                messageText = "📎 " + messageText
            }
        case _ as TelegramMediaMap:
            messageText = L.chat.listMap
        case _ as TelegramMediaContact:
            messageText = L.chat.listContact
        case let game as TelegramMediaGame:
            messageText = "🎮 \(game.title)"
        case let invoice as TelegramMediaInvoice:
            messageText = invoice.title
        case is TelegramMediaPoll, is TelegramMediaTodo:
            if let list = listPreview(media, innerSubject: innerSubject) {
                messageText = list.label + list.text
            }
        case let story as TelegramMediaStory:
            if message.isExpiredStory {
                if story.isMention {
                    if message.flags.contains(.Incoming) {
                        messageText = L.chat.serviceStoryExpiredMentionTextIncoming
                    } else if let peer = message.peers[message.id.peerId] {
                        messageText = L.chat.serviceStoryExpiredMentionTextOutgoing(peer.compactDisplayTitle)
                    }
                } else {
                    messageText = L.chatList.storyExpired
                }
            } else if let peer = message.peers[message.id.peerId] {
                if story.isMention {
                    if message.flags.contains(.Incoming) {
                        messageText = L.chat.serviceStoryMentioned(peer.compactDisplayTitle)
                    } else {
                        messageText = L.chat.serviceStoryMentionedYou(peer.compactDisplayTitle)
                    }
                } else {
                    messageText = L.chatList.story
                }
            }
        case let webpage as TelegramMediaWebpage:
            if case let .Loaded(content) = webpage.content {
                if let _ = content.image {
                    if mediaViewType == .emoji {
                        messageText = ("🖼 " + messageText)
                    }
                } else if let file = content.file {
                    if (file.isVideo && !file.isInstantVideo)  {
                        if mediaViewType == .emoji {
                            messageText = ("📹 " + messageText)
                        }
                    } else if file.isGraphicFile {
                        if mediaViewType == .emoji {
                            messageText = ("🖼 " + messageText)
                        }
                    }
                }
            }
        case _ as TelegramMediaWidget:
            if messageText.isEmpty {
                messageText = L.textUtils.widget
            }
        case _ as TelegramMediaUnsupported:
            if messageText.isEmpty {
                messageText = L.chat.messageUnsupported
            }
        default:
            break
        }
    }
    

    if notifications, message.flags.contains(.Incoming), message.storyAttribute != nil {
        return (text: L.notification.storyReply(messageText), justSpoiled: justSpoiled)
    }
    
    return (text: messageText, justSpoiled: justSpoiled)
    
}
