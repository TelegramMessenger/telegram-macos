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
            let template = input.template
            let author = template.range(of: "{author}", options: .literal)
            let task = input.title == nil ? nil : template.range(of: "{task}", options: .literal)
            let values = template.range(of: "{values}", options: .literal)
            let fields = [author, task, values].compactMap { $0 }.sorted { $0.lowerBound < $1.lowerBound }

            var text = ""
            var entities: [MessageTextEntity] = []
            var start = template.startIndex
            for range in fields {
                text += template[start..<range.lowerBound]
                start = range.upperBound
                if range == values {
                    entities = appendTodoItems(input.items, to: &text)
                } else if range == task, let title = input.title {
                    text += "'\(title)'"
                } else {
                    text += authorName
                }
            }
            text += template[start...]
            return (text, entities)
        case let .pollOptionAppended(option):
            return (L.textUtils.pollOptionAppended(authorName, option.text), [])
        case let .pollOptionDeleted(option):
            return (L.textUtils.pollOptionDeleted(authorName, option.text), [])
        default:
            return ("", [])
        }
    }
}

private func appendTodoItems(_ items: [TelegramMediaTodo.Item], to text: inout String) -> [MessageTextEntity] {
    var entities: [MessageTextEntity] = []
    var offset = text.utf16.count
    for (index, item) in items.enumerated() {
        let prefix = index == 0 ? "'" : ", '"
        text += prefix
        offset += prefix.utf16.count
        for entity in item.entities {
            let shifted = (entity.range.lowerBound + offset)..<(entity.range.upperBound + offset)
            entities.append(MessageTextEntity(range: shifted, type: entity.type))
        }
        text += item.text
        text += "'"
        offset += item.text.utf16.count + 1
    }
    return entities
}
