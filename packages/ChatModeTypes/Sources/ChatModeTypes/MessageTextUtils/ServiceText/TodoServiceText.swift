import Foundation
import TelegramCore

func todoServiceInputs(
    _ action: TelegramMediaActionType, media: TelegramMediaTodo, authoredByAccount: Bool
) -> (template: String, title: String?, items: [TelegramMediaTodo.Item])? {
    switch action {
    case let .todoCompletions(completed, incompleted):
        let markedIds = completed.isEmpty ? incompleted : completed
        let marked = media.items.filter { markedIds.contains($0.id) }
        let template: String
        if !completed.isEmpty {
            template = authoredByAccount ? L.chat.serviceTodoMarkedDoneYou : L.chat.serviceTodoMarkedDone
        } else if !incompleted.isEmpty {
            template = authoredByAccount ? L.chat.serviceTodoMarkedUndoneYou : L.chat.serviceTodoMarkedUndone
        } else {
            template = ""
        }
        return (template, nil, marked)
    case let .todoAppendTasks(tasks):
        let isMultiple = tasks.count > 1
        let template: String
        if authoredByAccount {
            template = isMultiple ? L.chat.serviceTodoAddedMultiYou : L.chat.serviceTodoAddedYou
        } else {
            template = isMultiple ? L.chat.serviceTodoAddedMulti : L.chat.serviceTodoAdded
        }
        return (template, media.text, tasks)
    default:
        return nil
    }
}

extension ServiceTextContext {
    func todoText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        switch action {
        case .todoCompletions, .todoAppendTasks:
            guard let reply = message.replyAttribute,
                  let media = message.associatedMessages[reply.messageId]?.media.first as? TelegramMediaTodo,
                  let input = todoServiceInputs(action, media: media, authoredByAccount: authorId == accountPeerId),
                  input.title != nil || !input.template.isEmpty else { return ("", []) }
            let (values, entities) = quotedTodoItems(input.items)
            var text = input.template
            let authorRange = text.nsstring.range(of: "{author}")
            if authorRange.location != NSNotFound {
                text = text.nsstring.replacingCharacters(in: authorRange, with: authorName)
            }
            if let title = input.title {
                let taskRange = text.nsstring.range(of: "{task}")
                if taskRange.location != NSNotFound {
                    text = text.nsstring.replacingCharacters(in: taskRange, with: "'\(title)'")
                }
            }
            let valuesRange = text.nsstring.range(of: "{values}")
            if valuesRange.location != NSNotFound {
                text = text.nsstring.replacingCharacters(in: valuesRange, with: values)
            }
            let offset = valuesRange.location
            let shiftedEntities = entities.map {
                MessageTextEntity(range: ($0.range.lowerBound + offset)..<($0.range.upperBound + offset), type: $0.type)
            }
            return (text, shiftedEntities)
        case let .pollOptionAppended(option):
            return (L.textUtils.pollOptionAppended(authorName, option.text), [])
        case let .pollOptionDeleted(option):
            return (L.textUtils.pollOptionDeleted(authorName, option.text), [])
        default:
            return ("", [])
        }
    }
}

func quotedTodoItems(_ items: [TelegramMediaTodo.Item]) -> (String, [MessageTextEntity]) {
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
        offset += item.text.utf16.count

        resultString += "'"
        offset += 1

        if index < items.count - 1 {
            resultString += ", "
            offset += 2
        }
    }

    return (resultString, entities)
}
