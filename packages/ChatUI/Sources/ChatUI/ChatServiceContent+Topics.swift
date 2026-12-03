import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import Localization
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer

extension ChatServiceContent {
    mutating func topicText(_ action: TelegramMediaActionType) {
        let message = self.message
        let chatInteraction = self.chatInteraction
        let context = self.context
        let theme = self.theme
        let grayTextColor = self.grayTextColor
        let authorId = self.authorId
        let authorName = self.authorName
        let attributedString = self.attributedString
        switch action {
        case let .topicCreated(title, _, iconFileId):
            let text: String
            if let iconFileId = iconFileId {
                text = L.chat.serviceGroupTopicCreatedIcon("~~\(iconFileId)~~", title.prefixWithDots(30))
            } else {
                text = L.chat.serviceGroupTopicCreated(title)
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            if let fileId = iconFileId {
                let range = text.nsstring.range(of: "~~\(fileId)~~")
                if range.location != NSNotFound {
                    InlineStickerItem.apply(to: attributedString, associatedMedia: [:], entities: [.init(range: range.lowerBound ..< range.upperBound, type: .CustomEmoji(stickerPack: nil, fileId: fileId))], isPremium: context.isPremium)
                }
            }
        case let .topicEdited(components):
            let text: String
            var fileId: Int64? = nil
            if let component = components.first {
                switch component {
                case let .title(title):
                    if authorId == context.peerId {
                        text = L.chat.serviceGroupTopicEditedYouTitle(title.prefixWithDots(30))
                    } else {
                        text = L.chat.serviceGroupTopicEditedTitle(authorName, title.prefixWithDots(30))
                    }
                case let .iconFileId(iconFileId):
                    fileId = iconFileId
                    if let iconFileId = iconFileId {
                        if authorId == context.peerId {
                            text = L.chat.serviceGroupTopicEditedYouIcon("~~\(iconFileId)~~")
                        } else {
                            text = L.chat.serviceGroupTopicEditedIcon(authorName, "~~\(iconFileId)~~")
                        }
                    } else {
                        if authorId == context.peerId {
                            text = L.chat.serviceGroupTopicEditedYouIconRemoved
                        } else {
                            text = L.chat.serviceGroupTopicEditedIconRemoved(authorName)
                        }
                    }
                case let .isClosed(closed):
                    if authorId == context.peerId {
                        if closed {
                            text = L.chat.serviceGroupTopicEditedYouPaused
                        } else {
                            text = L.chat.serviceGroupTopicEditedYouResumed
                        }
                    } else {
                        if closed {
                            text = L.chat.serviceGroupTopicEditedPaused(authorName)
                        } else {
                            text = L.chat.serviceGroupTopicEditedResumed(authorName)
                        }
                    }
                case let .isHidden(hidden):
                    if authorId == context.peerId {
                        if hidden {
                            text = L.chat.serviceGroupTopicEditedYouHided
                        } else {
                            text = L.chat.serviceGroupTopicEditedYouUnhided
                        }
                    } else {
                        if hidden {
                            text = L.chat.serviceGroupTopicEditedHided(authorName)
                        } else {
                            text = L.chat.serviceGroupTopicEditedUnhided(authorName)
                        }
                    }
                }
            } else {
                var title: String = ""
                var iconFileId: Int64?
                for component in components {
                    switch component {
                    case let .title(value):
                        title = value.prefixWithDots(30)
                    case let .iconFileId(value):
                        iconFileId = value
                    case .isClosed:
                        break
                    case .isHidden:
                        break
                    }
                }
                fileId = iconFileId
                if let iconFileId = iconFileId {
                    if authorId == context.peerId {
                        text = L.chat.serviceGroupTopicEditedYouMixed("~~\(iconFileId)~~", title)
                    } else {
                        text = L.chat.serviceGroupTopicEditedMixed(authorName, "~~\(iconFileId)~~", title)
                    }
                } else {
                    if authorId == context.peerId {
                        text = L.chat.serviceGroupTopicEditedYouTitle(title)
                    } else {
                        text = L.chat.serviceGroupTopicEditedTitle(authorName, title)
                    }
                }
            }
            let _ =  attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            
           
            if let fileId = fileId {
                let range = text.nsstring.range(of: "~~\(fileId)~~")
                if range.location != NSNotFound {
                    InlineStickerItem.apply(to: attributedString, associatedMedia: [:], entities: [.init(range: range.lowerBound ..< range.upperBound, type: .CustomEmoji(stickerPack: nil, fileId: fileId))], isPremium: context.isPremium)
                }
            }
            
            linkAuthorName()
        case let .todoCompletions(completed, incompleted):
            
            let todo: Message?
            if let replyAttribute = message.replyAttribute {
                todo = message.associatedMessages[replyAttribute.messageId]
            } else {
                todo = nil
            }
            
            guard let todo, let todoMedia = todo.media.first as? TelegramMediaTodo else {
                break
            }
            
            let marked = !completed.isEmpty ? todoMedia.items.filter({ completed.contains($0.id) }) : todoMedia.items.filter({ incompleted.contains($0.id) })

            
            let makeValues: ([TelegramMediaTodo.Item]) -> (String, [MessageTextEntity]) = { items in
                var resultString = ""
                var entities: [MessageTextEntity] = []
                var offset = 0

                for (index, item) in items.enumerated() {
                    resultString += "'"
                    offset += 1

                    for entity in item.entities {
                        let adjustedRange = (entity.range.lowerBound + offset)..<(entity.range.upperBound + offset)
                        entities.append(MessageTextEntity(range: adjustedRange, type: entity.type))
                    }

                    resultString += item.text
                    offset += item.text.count

                    resultString += "'"
                    offset += 1

                    if index < items.count - 1 {
                        resultString += ", "
                        offset += 2
                    }
                }

                return (resultString, entities)
            }

            var rawString: String

                        
            if !completed.isEmpty {
                if authorId == context.peerId {
                    rawString = L.chat.serviceTodoMarkedDoneYou
                } else {
                    rawString = L.chat.serviceTodoMarkedDone
                }
            } else if !incompleted.isEmpty {
                if authorId == context.peerId {
                    rawString = L.chat.serviceTodoMarkedUndoneYou
                } else {
                    rawString = L.chat.serviceTodoMarkedUndone
                }
            } else {
                rawString = ""
            }
            
            if !rawString.isEmpty {
                
                let values = makeValues(marked)

                let authorRange = rawString.nsstring.range(of: "{author}")
                if authorRange.location != NSNotFound {
                    rawString = rawString.nsstring.replacingCharacters(in: authorRange, with: authorName)
                }
                let valuesRange = rawString.nsstring.range(of: "{values}")
                let valuesLength = values.0.length
                if valuesRange.location != NSNotFound {
                    rawString = rawString.nsstring.replacingCharacters(in: valuesRange, with: values.0)
                }

                let offset = valuesRange.location

                var entities: [MessageTextEntity] = []

                for entity in values.1 {
                    entities.append(.init(range: entity.range.lowerBound + offset ..< entity.range.upperBound + offset, type: entity.type))
                }

                let _ = attributedString.append(string: rawString, color: grayTextColor, font: NSFont.normal(theme.fontSize))

                if valuesRange.location != NSNotFound {
                    let range = NSMakeRange(offset, valuesLength)
                    attributedString.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                        chatInteraction?.focusMessageId(nil, .init(messageId: todo.id, string: nil), .CenterEmpty)
                    }), for: range, color: grayTextColor)
                    attributedString.addAttribute(NSAttributedString.Key.font, value: NSFont.medium(theme.fontSize), range: range)
                }

                InlineStickerItem.apply(to: attributedString, associatedMedia: [:], entities: entities, isPremium: context.isPremium)

            }
            
            linkAuthorName()
        case let .todoAppendTasks(tasks):
            let todo: Message?
            if let replyAttribute = message.replyAttribute {
                todo = message.associatedMessages[replyAttribute.messageId]
            } else {
                todo = nil
            }

            guard let todo, let todoMedia = todo.media.first as? TelegramMediaTodo else {
                break
            }

            let makeValues: ([TelegramMediaTodo.Item]) -> (String, [MessageTextEntity]) = { items in
                var resultString = ""
                var entities: [MessageTextEntity] = []
                var offset = 0

                for (index, item) in items.enumerated() {
                    resultString += "'"
                    offset += 1

                    for entity in item.entities {
                        let adjustedRange = (entity.range.lowerBound + offset)..<(entity.range.upperBound + offset)
                        entities.append(MessageTextEntity(range: adjustedRange, type: entity.type))
                    }

                    resultString += item.text
                    offset += item.text.count

                    resultString += "'"
                    offset += 1

                    if index < items.count - 1 {
                        resultString += ", "
                        offset += 2
                    }
                }

                return (resultString, entities)
            }

            let isMultiple = tasks.count > 1
            var rawString: String

            if authorId == context.peerId {
                rawString = isMultiple ? L.chat.serviceTodoAddedMultiYou : L.chat.serviceTodoAddedYou
            } else {
                rawString = isMultiple ? L.chat.serviceTodoAddedMulti : L.chat.serviceTodoAdded
            }

            if !rawString.isEmpty {
                let values = makeValues(tasks)

                let authorRange = rawString.nsstring.range(of: "{author}")
                if authorRange.location != NSNotFound {
                    rawString = rawString.nsstring.replacingCharacters(in: authorRange, with: authorName)
                }

                let taskTitle = "'\(todoMedia.text)'"
                let taskRange = rawString.nsstring.range(of: "{task}")
                if taskRange.location != NSNotFound {
                    rawString = rawString.nsstring.replacingCharacters(in: taskRange, with: taskTitle)
                }

                let valuesRange = rawString.nsstring.range(of: "{values}")
                let valuesLength = values.0.length
                if valuesRange.location != NSNotFound {
                    rawString = rawString.nsstring.replacingCharacters(in: valuesRange, with: values.0)
                }

                let offset = valuesRange.location

                var entities: [MessageTextEntity] = []
                for entity in values.1 {
                    entities.append(.init(range: entity.range.lowerBound + offset ..< entity.range.upperBound + offset, type: entity.type))
                }

                let _ = attributedString.append(string: rawString, color: grayTextColor, font: NSFont.normal(theme.fontSize))

                if valuesRange.location != NSNotFound {
                    let range = NSMakeRange(offset, valuesLength)
                    attributedString.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                        chatInteraction?.focusMessageId(nil, .init(messageId: todo.id, string: nil), .CenterEmpty)
                    }), for: range, color: grayTextColor)
                    attributedString.addAttribute(NSAttributedString.Key.font, value: NSFont.medium(theme.fontSize), range: range)
                }

                InlineStickerItem.apply(to: attributedString, associatedMedia: [:], entities: entities, isPremium: context.isPremium)
            }

            linkAuthorName()
        case let .pollOptionAppended(option):
            let pollMessage: Message?
            if let replyAttribute = message.replyAttribute {
                pollMessage = message.associatedMessages[replyAttribute.messageId]
            } else {
                pollMessage = nil
            }

            let optionText = "'\(option.text)'"
            appendLinkingAuthor(L.chatService.pollOptionAppended(authorName, optionText), color: grayTextColor, font: .normal(theme.fontSize))
            if let pollMessage = pollMessage {
                let optionRange = attributedString.string.nsstring.range(of: optionText)
                if optionRange.location != NSNotFound {
                    attributedString.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                        chatInteraction?.focusMessageId(nil, .init(messageId: pollMessage.id, string: nil, pollOptionId: option.opaqueIdentifier), .CenterEmpty)
                    }), for: optionRange, color: grayTextColor)
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: optionRange)
                }
            }
        case let .pollOptionDeleted(option):
            let pollMessage: Message?
            if let replyAttribute = message.replyAttribute {
                pollMessage = message.associatedMessages[replyAttribute.messageId]
            } else {
                pollMessage = nil
            }

            let optionText = "'\(option.text)'"
            appendLinkingAuthor(L.chatService.pollOptionDeleted(authorName, optionText), color: grayTextColor, font: .normal(theme.fontSize))
            if let pollMessage = pollMessage {
                let optionRange = attributedString.string.nsstring.range(of: optionText)
                if optionRange.location != NSNotFound {
                    attributedString.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                        chatInteraction?.focusMessageId(nil, .init(messageId: pollMessage.id, string: nil), .CenterEmpty)
                    }), for: optionRange, color: grayTextColor)
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: optionRange)
                }
            }
        default:
            break
        }
    }
}
