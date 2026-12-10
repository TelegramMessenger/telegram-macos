import Cocoa
import MessageDateFormatting
import TelegramCore
import Postbox
import LoomNative
import SwiftSignalKit
import CurrencyFormat
import ColorPalette
import InputView
import Localization
import TelegramTheme
import TelegramUtils
import MessageMedia
import MessageUtils
import TelegramContext
import InlineStickerLayer

public func chatListText(account:Account, for message:Message?, messagesCount: Int = 1, renderedPeer:EngineRenderedPeer? = nil, draft:EngineChatList.Draft? = nil, folder: Bool = false, applyUserName: Bool = false, isPremium: Bool = false, isReplied: Bool = false, notifications: Bool = false, innerSubject: EngineMessageReplyInnerSubject? = nil) -> NSAttributedString {
    return chatListTextBody(account: account, for: message, messagesCount: messagesCount, renderedPeer: renderedPeer, draft: draft, folder: folder, applyUserName: applyUserName, isPremium: isPremium, isReplied: isReplied, notifications: notifications, innerSubject: innerSubject).normalizedMarkOrder
}

private func chatListTextBody(account:Account, for message:Message?, messagesCount: Int = 1, renderedPeer:EngineRenderedPeer? = nil, draft:EngineChatList.Draft? = nil, folder: Bool = false, applyUserName: Bool = false, isPremium: Bool = false, isReplied: Bool = false, notifications: Bool = false, innerSubject: EngineMessageReplyInnerSubject? = nil) -> NSAttributedString {
    
    
    if let draft = draft, !draft.text.isEmpty {
        let mutableAttributedText = NSMutableAttributedString()
        _ = mutableAttributedText.append(string: "\(L.chatList.draft) ", color: theme.colors.redUI, font: .normal(.text))
        
        let textAttr = NSMutableAttributedString()
        _ = textAttr.append(string: draft.text, color: theme.chatList.grayTextColor, font: .normal(.text))
        
        InlineStickerItem.apply(to: textAttr, associatedMedia: [:], entities:  draft.entities, isPremium: isPremium, ignoreSpoiler: true)

        mutableAttributedText.append(textAttr)
        
        mutableAttributedText.setSelected(color: theme.colors.listSelectionGrayText, range: mutableAttributedText.range)
        
        return mutableAttributedText.trimNewLinesToSpace
    }
        
    if let renderedPeer = renderedPeer {
        if let peer = renderedPeer.peers[renderedPeer.peerId]?._asPeer() as? TelegramSecretChat {
            let subAttr = NSMutableAttributedString()
            switch peer.embeddedState {
            case .terminated:
                _ = subAttr.append(string: L.chatList.secretChatTerminated, color: theme.chatList.grayTextColor, font: .normal(.text))
            case .handshake:
            _ = subAttr.append(string: L.chatList.secretChatExKeys, color: theme.chatList.grayTextColor, font: .normal(.text))
            case .active:
                if message == nil {
                    let title:String = renderedPeer.chatMainPeer?._asPeer().displayTitle ?? L.peer.deletedUser
                    switch peer.role {
                    case .creator:
                        _ = subAttr.append(string: L.chatList.secretChatJoined(title), color: theme.chatList.grayTextColor, font: .normal(.text))
                    case .participant:
                        _ = subAttr.append(string: L.chatList.secretChatCreated(title), color: theme.chatList.grayTextColor, font: .normal(.text))
                    }
                    
                }
            }
            subAttr.setSelected(color: theme.colors.listSelectionGrayText, range: subAttr.range)
            if subAttr.length > 0 {
                return subAttr
            }
        }
    }

    if let message = message {
    
        
        if message.text.isEmpty, message.media.isEmpty, let rich = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first {
            let preview = instantPagePreview(rich.instantPage)
            if !preview.text.isEmpty {
                let attr = NSMutableAttributedString()
                _ = attr.append(string: preview.text, color: theme.chatList.grayTextColor, font: .normal(.text))
                if !notifications {
                    InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: preview.entities, isPremium: isPremium, ignoreSpoiler: true)
                }
                attr.setSelected(color: theme.colors.listSelectionGrayText, range: attr.range)
                return attr
            }
        }

        if message.text.isEmpty && message.media.isEmpty {
            let attr = NSMutableAttributedString()
            _ = attr.append(string: L.chatList.unsupportedMessage, color: theme.chatList.grayTextColor, font: .normal(.text))
            attr.setSelected(color: theme.colors.listSelectionGrayText, range: attr.range)
            return attr
        }
        
        let peer = coreMessageMainPeer(message)
        
        
        var mediaViewType: MessageTextMediaViewType = .emoji
        if !message.containsSecretMedia {
            for media in message.media {
                if let _ = media as? TelegramMediaImage {
                    mediaViewType = .text
                } else if let file = media as? TelegramMediaFile {
                    if (file.isVideo && !file.isInstantVideo) || file.isGraphicFile {
                        mediaViewType = .text
                    }
                } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                    if let _ = content.image {
                        mediaViewType = .text
                    } else if let file = content.file {
                        if (file.isVideo && !file.isInstantVideo) || file.isGraphicFile {
                            mediaViewType = .text
                        }
                    }
                }
            }
        }
        
        let (messageText, justSpoiled) = pullText(from: message, mediaViewType: mediaViewType, messagesCount: messagesCount, notifications: notifications, innerSubject: innerSubject)
        let attributedText: NSMutableAttributedString = NSMutableAttributedString()

        
        if messageText.length > 0 {
            
            if !isReplied {
                if folder, let peer = peer {
                    _ = attributedText.append(string: peer.displayTitle + "\r", color: theme.chatList.peerTextColor, font: .normal(.text))
                }
                if let author = message.author as? TelegramChannel, let peer = peer, peer.isGroup || peer.isSupergroup, applyUserName {
                    var peerText: String = (!message.flags.contains(.Incoming) ? "\(L.chatList.you)" : author.displayTitle)
                    
                    peerText += (folder ? ": " : "\r")
                    _ = attributedText.append(string: peerText, color: theme.chatList.peerTextColor, font: .normal(.text))
                    _ = attributedText.append(string: messageText as String, color: theme.chatList.grayTextColor, font: .normal(.text))
                } else if let author = message.author as? TelegramUser, let peer = peer, peer as? TelegramUser == nil, !peer.isChannel, applyUserName {
                    var peerText: String = (author.id == account.peerId ? "\(L.chatList.you)" : author.displayTitle)
                    
                    peerText += (folder ? ": " : "\r")
                    _ = attributedText.append(string: peerText, color: theme.chatList.peerTextColor, font: .normal(.text))
                    _ = attributedText.append(string: messageText as String, color: theme.chatList.grayTextColor, font: .normal(.text))
                } else {
                    _ = attributedText.append(string: messageText as String, color: theme.chatList.grayTextColor, font: .normal(.text))
                }
            } else {
                _ = attributedText.append(string: messageText as String, color: theme.chatList.grayTextColor, font: .normal(.text))
            }
            
            attributedText.setSelected(color: theme.colors.listSelectionGrayText, range: attributedText.range)
            
            if let media = message.media.first as? TelegramMediaPoll, !notifications {
                InlineStickerItem.apply(to: attributedText, associatedMedia: message.associatedMedia, entities: media.textEntities, isPremium: true, offset: 3)
            }
            if let media = message.media.first as? TelegramMediaTodo, !notifications {
                InlineStickerItem.apply(to: attributedText, associatedMedia: message.associatedMedia, entities: media.textEntities, isPremium: true, offset: 3)
            }
            
           
        } else if let action = message.extendedMedia as? TelegramMediaAction {
            let service = serviceMessageText(message, account:account, isReplied: isReplied)
            let gramTransferText = isReplied || folder ? nil : incomingGramTransferPreviewText(message, accountPeerId: account.peerId, includeDiamond: notifications)
            _ = attributedText.append(string: gramTransferText ?? service.0, color: theme.chatList.grayTextColor, font: .normal(.text))
            attributedText.detectBoldColorInString(with: .normal(.text))
            attributedText.setSelected(color: theme.colors.listSelectionGrayText, range: attributedText.range)
            
            if case let .paymentSent(currency, _, _, _, _) = action.action {
                if currency == XTR {
                    attributedText.insertEmbedded(.embedded(name: XTR_ICON, color: theme.chatList.grayTextColor, resize: false), for: XTR)
                }
            } else if case let .paymentRefunded(_, currency, _, _, _) = action.action {
                if currency == XTR {
                    attributedText.insertEmbedded(.embedded(name: XTR_ICON, color: theme.chatList.grayTextColor, resize: false), for: XTR)
                }
            }
            
            InlineStickerItem.apply(to: attributedText, associatedMedia: service.2, entities: service.1, isPremium: isPremium)
            
        } else if let media = message.anyMedia as? TelegramMediaExpiredContent {
            let text:String
            switch media.data {
            case .image:
                text = L.serviceMessage.expiredPhoto
            case .file:
                text = L.serviceMessage.expiredVideo
            case .voiceMessage:
                text = L.serviceMessage.expiredVoiceMessage
            case .videoMessage:
                text = L.serviceMessage.expiredVideoMessage
            }
            _ = attributedText.append(string: text, color: theme.chatList.grayTextColor, font: .normal(.text))
            attributedText.setSelected(color: theme.colors.listSelectionGrayText,range: attributedText.range)
        }
        
        var effective: Message = message
        if !(message.extendedMedia is TelegramMediaAction) {
            for attribute in message.attributes {
                if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                    if let action = message.extendedMedia as? TelegramMediaAction {
                        switch action.action {
                        case .pinnedMessageUpdated:
                            effective = message
                        default:
                            break
                        }
                    }
                }
            }
        }
        if !applyUserName {
            let range = attributedText.string.nsstring.range(of: justSpoiled)
        
            if range.location != NSNotFound {
                InlineStickerItem.apply(to: attributedText, associatedMedia: effective.associatedMedia, entities:  effective.entities, isPremium: isPremium, ignoreSpoiler: true, offset: range.location)
                
                var fontAttributes: [(NSRange, ChatTextFontAttributes)] = []
                
                for entity in effective.entities {
                    let lower = entity.range.lowerBound + range.location
                    let upper = entity.range.upperBound + range.location
                    let range = NSRange(location: lower, length: upper - lower)
                    
                    inner: switch entity.type {
                    case .Strikethrough:
                        let intersection = attributedText.range.intersection(range)
                        if let range = intersection {
                            attributedText.addAttribute(.strikethroughStyle, value: true, range: range)
                        }
                    case .Underline:
                        break
                    case .Bold:
                        break
                    case .Italic:
                        fontAttributes.append((range, .italic))
                        break
                    case .Code, .Pre:
                        fontAttributes.append((range, .monospace))
                        break
                    default:
                        break inner
                    }
                    
                }
                
                for (i, (range, attr)) in fontAttributes.enumerated() {
                    var font: NSFont?
                    var intersects:[(NSRange, ChatTextFontAttributes)] = []
                    
                    for (j, value) in fontAttributes.enumerated() {
                        if j != i {
                            if let intersection = value.0.intersection(range) {
                                intersects.append((intersection, value.1))
                            }
                        }
                    }
                                
                    switch attr {
                    case .monospace, .blockQuote:
                        font = .code(.text)
                    case .italic:
                        font = .italic(.text)
                    case .bold:
                        font = .bold(.text)
                    default:
                        break
                    }
                    if let font = font {
                        let intersection = attributedText.range.intersection(range)
                        if let range = intersection {
                            attributedText.addAttribute(.font, value: font, range: range)
                        }
                    }
                    
                     for intersect in intersects {
                         var font: NSFont? = nil
                         loop: switch intersect.1 {
                         case .italic:
                             switch attr {
                             case .bold:
                                 font = .boldItalic(.text)
                             default:
                                 break loop
                             }
                         case .bold:
                            switch attr {
                            case .bold:
                                font = .boldItalic(.text)
                            default:
                                break loop
                            }
                         default:
                             break loop
                             
                         }
                         if let font = font {
                             let intersection = attributedText.range.intersection(range)
                             if let range = intersection {
                                 attributedText.addAttribute(.font, value: font, range: range)
                             }
                         }
                     }
                }

                var formattedDateReplacements: [(NSRange, String, Int32, Bool)] = []
                for entity in effective.entities {
                    if case let .FormattedDate(format, date) = entity.type {
                        let effectiveFormat = format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false)
                        let formattedDate = formatDateTimeEntity(format: effectiveFormat, date: date)
                        let isRelative: Bool
                        if case .relative = format {
                            isRelative = true
                        } else {
                            isRelative = false
                        }
                        let lower = entity.range.lowerBound + range.location
                        let upper = entity.range.upperBound + range.location
                        let entityRange = NSRange(location: lower, length: upper - lower)
                        if let intersection = attributedText.range.intersection(entityRange) {
                            formattedDateReplacements.append((intersection, formattedDate, date, isRelative))
                        }
                    }
                }
                for (entityRange, formattedDate, date, isRelative) in formattedDateReplacements.reversed() {
                    let currentAttributes = attributedText.attributes(at: entityRange.location, effectiveRange: nil)
                    var updatedAttributes = currentAttributes
                    updatedAttributes[TextInputAttributes.formattedDate] = TextViewFormattedDateData(text: formattedDate, date: date, isRelative: isRelative)
                    if isRelative {
                        attributedText.replaceCharacters(in: entityRange, with: NSAttributedString(string: formattedDate, attributes: updatedAttributes))
                    } else {
                        attributedText.addAttributes(updatedAttributes, range: entityRange)
                    }
                }

            }
            return attributedText.trimNewLinesToSpace
        } else {
            return attributedText
        }
        

    }
    return NSAttributedString()
}
