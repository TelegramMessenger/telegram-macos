import Cocoa
import TelegramCore
import TGCurrencyFormatter
import Postbox
import LoomNative
import SwiftSignalKit
import CurrencyFormat
import ColorPalette
import InputView
import Localization
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import TelegramContext
import SecureIdUtils
import InlineStickerLayer

extension ServiceTextContext {
    func todoText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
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
            
            var rawString: String

                        
            if !completed.isEmpty {
                if authorId == accountPeerId {
                    rawString = L.chat.serviceTodoMarkedDoneYou
                } else {
                    rawString = L.chat.serviceTodoMarkedDone
                }
            } else if !incompleted.isEmpty {
                if authorId == accountPeerId {
                    rawString = L.chat.serviceTodoMarkedUndoneYou
                } else {
                    rawString = L.chat.serviceTodoMarkedUndone
                }
            } else {
                rawString = ""
            }
            
            if !rawString.isEmpty {
                
                let values = quotedTodoItems(marked)
                
                let valuesRange = rawString.nsstring.range(of: "{values}")
                if valuesRange.location != NSNotFound {
                    rawString = rawString.nsstring.replacingCharacters(in: valuesRange, with: values.0)
                }
                let authorRange = rawString.nsstring.range(of: "{author}")
                if authorRange.location != NSNotFound {
                    rawString = rawString.nsstring.replacingCharacters(in: authorRange, with: authorName)
                }
                
                var offset = valuesRange.location
                if authorRange.location != NSNotFound {
                    offset += (authorName.length - authorRange.length)
                }
                
                for entity in values.1 {
                    entities.append(.init(range: entity.range.lowerBound + offset ..< entity.range.upperBound + offset, type: entity.type))
                }
            }
            text = rawString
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

            var rawString: String

            let isMultiple = tasks.count > 1

            if authorId == accountPeerId {
                rawString = isMultiple ? L.chat.serviceTodoAddedMultiYou : L.chat.serviceTodoAddedYou
            } else {
                rawString = isMultiple ? L.chat.serviceTodoAddedMulti : L.chat.serviceTodoAdded
            }

            let values = quotedTodoItems(tasks)

            let valuesRange = rawString.nsstring.range(of: "{values}")
            if valuesRange.location != NSNotFound {
                rawString = rawString.nsstring.replacingCharacters(in: valuesRange, with: values.0)
            }

            let authorRange = rawString.nsstring.range(of: "{author}")
            if authorRange.location != NSNotFound {
                rawString = rawString.nsstring.replacingCharacters(in: authorRange, with: authorName)
            }

            let taskTitle = "'\(todoMedia.text)'"
            let taskRange = rawString.nsstring.range(of: "{task}")
            if taskRange.location != NSNotFound {
                rawString = rawString.nsstring.replacingCharacters(in: taskRange, with: taskTitle)
            }

            var offset = valuesRange.location
            if authorRange.location != NSNotFound {
                offset += (authorName.length - authorRange.length)
            }
            if taskRange.location != NSNotFound {
                offset += (taskTitle.length - taskRange.length)
            }

            for entity in values.1 {
                entities.append(.init(range: entity.range.lowerBound + offset ..< entity.range.upperBound + offset, type: entity.type))
            }

            text = rawString
        case let .pollOptionAppended(option):
            text = L.textUtils.pollOptionAppended(authorName, option.text)
        case let .pollOptionDeleted(option):
            text = L.textUtils.pollOptionDeleted(authorName, option.text)
        default:
            break
        }
        return (text, entities)
    }
}

private func quotedTodoItems(_ items: [TelegramMediaTodo.Item]) -> (String, [MessageTextEntity]) {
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
