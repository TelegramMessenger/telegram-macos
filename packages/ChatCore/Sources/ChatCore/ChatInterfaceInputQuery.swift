import ChatInputText
import ChatMessageRules
import Strings

public func textInputStateContextQueryRangeAndType(
    _ inputState: ChatTextInputState,
    includeContext: Bool = true
) -> (Range<String.Index>, PossibleContextQueryTypes, Range<String.Index>?)? {
    textInputContextQueryRangeAndType(in: inputState.inputText, selection: inputState.selectionRange, includeContext: includeContext)
}

func inputContextQueryForChatPresentationIntefaceState(
    _ chatPresentationInterfaceState: ChatPresentationInterfaceState,
    includeContext: Bool
) -> ChatPresentationInputQuery {
    let inputState = chatPresentationInterfaceState.effectiveInput
    guard let (possibleQueryRange, possibleTypes, additionalStringRange) = textInputStateContextQueryRangeAndType(inputState, includeContext: includeContext) else {
        return chatPresentationInterfaceState.botMenu?.revealed == true ? .command("") : .none
    }

    if chatPresentationInterfaceState.state == .editing,
       possibleTypes != [.contextRequest],
       possibleTypes != [.mention],
       possibleTypes != [.emoji] {
        return .none
    }

    if chatPresentationInterfaceState.botMenu?.revealed == true {
        return .command("")
    }

    let query = String(inputState.inputText[possibleQueryRange])
    switch possibleTypes {
    case .hashtag:
        return .hashtag(query)
    case .mention:
        let isAtStart = inputState.inputText.startIndex == inputState.inputText.index(before: possibleQueryRange.lowerBound)
        return .mention(query: query, includeRecent: isAtStart && chatPresentationInterfaceState.state == .normal)
    case .command:
        return .command(query)
    case .contextRequest:
        guard let additionalStringRange else { return .none }
        return .contextRequest(addressName: query, query: String(inputState.inputText[additionalStringRange]))
    case let types where types.contains(.stickers):
        return inputState.isFirstAnimatedEmoji(query) ? .none : .stickers(query.basicEmoji.0)
    case .emoji:
        return .emoji(query, firstWord: query.count == 1 && hasNonLetterCharacter(query))
    case .emojiFast:
        return .emoji(query, firstWord: true)
    default:
        return .none
    }
}
