import Foundation
import InputView
import Strings

public struct PossibleContextQueryTypes: OptionSet {
    public var rawValue: Int32

    public init() {
        self.rawValue = 0
    }

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let hashtag = PossibleContextQueryTypes(rawValue: (1 << 0))
    public static let mention = PossibleContextQueryTypes(rawValue: (1 << 1))
    public static let command = PossibleContextQueryTypes(rawValue: (1 << 2))
    public static let contextRequest = PossibleContextQueryTypes(rawValue: (1 << 3))
    public static let stickers = PossibleContextQueryTypes(rawValue: (1 << 4))
    public static let emoji = PossibleContextQueryTypes(rawValue: (1 << 5))
    public static let emojiFast = PossibleContextQueryTypes(rawValue: (1 << 6))
    public static let swapEmoji = PossibleContextQueryTypes(rawValue: (1 << 7))
}

private let contextQueryCharacterSet: CharacterSet = {
    var characterSet = CharacterSet.alphanumerics
    characterSet.insert(charactersIn: "#@/:")
    return characterSet
}()

private let alphanumericCharacterSet = CharacterSet.alphanumerics
private let letterCharacterSet = CharacterSet.letters

private func isContextAddressCharacter(_ character: Character) -> Bool {
    if let ascii = character.asciiValue {
        return (ascii >= 0x61 && ascii <= 0x7A)
            || (ascii >= 0x41 && ascii <= 0x5A)
            || (ascii >= 0x30 && ascii <= 0x39)
            || ascii == 0x5F
    }
    return (character >= "a" && character <= "z")
        || (character >= "A" && character <= "Z")
        || (character >= "0" && character <= "9")
        || character == "_"
}

private func contextRequestRanges(in text: String) -> (address: Range<String.Index>, query: Range<String.Index>)? {
    guard text.hasPrefix("@"), text != "@" else {
        return nil
    }
    let startIndex = text.index(after: text.startIndex)
    var index = startIndex
    while index < text.endIndex {
        let character = text[index]
        if character == " " {
            guard index != startIndex else {
                return nil
            }
            let queryStart = text.index(after: index)
            return (startIndex ..< index, queryStart ..< text.endIndex)
        }
        guard isContextAddressCharacter(character) else {
            return nil
        }
        index = text.index(after: index)
    }
    return nil
}

private func substringContainsOnlyEmoji(_ slice: Substring) -> Bool {
    guard !slice.isEmpty else {
        return false
    }
    var nextShouldBeVariationSelector = false
    for scalar in slice.unicodeScalars {
        if nextShouldBeVariationSelector {
            if scalar == UnicodeScalar.VariationSelector {
                nextShouldBeVariationSelector = false
                continue
            }
            return false
        }
        if !scalar.isEmoji && scalar.maybeEmoji {
            nextShouldBeVariationSelector = true
        } else if !scalar.isEmoji && scalar != UnicodeScalar.ZeroWidthJoiner {
            return false
        }
    }
    return !nextShouldBeVariationSelector
}

private func isSingleEmojiSelection(_ slice: Substring) -> Bool {
    guard !slice.isEmpty, slice.unicodeScalars.contains(where: \.isEmoji) else {
        return false
    }
    return String(slice).isSingleEmoji
}

private func hasNonLetterCharacter(_ text: String) -> Bool {
    for byte in text.utf8 {
        if byte >= 0x80 {
            return !text.trimmingCharacters(in: letterCharacterSet).isEmpty
        }
        let isASCIILetter = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
        if !isASCIILetter {
            return true
        }
    }
    return false
}

private func triggerType(for character: Character, at index: String.Index, startIndex: String.Index) -> PossibleContextQueryTypes? {
    switch character {
    case "#":
        return .hashtag
    case "@":
        return .mention
    case "/" where index == startIndex:
        return .command
    case ":":
        return .emoji
    default:
        return nil
    }
}

private func isTriggerValid(
    in text: String,
    triggerIndex: String.Index,
    queryStart: String.Index,
    maxIndex: String.Index,
    type: PossibleContextQueryTypes
) -> Bool {
    if triggerIndex != text.startIndex {
        let previousIndex = text.index(before: triggerIndex)
        if let scalar = text[previousIndex].unicodeScalars.first,
           alphanumericCharacterSet.contains(scalar),
           text[previousIndex] != "\n" {
            return false
        }
        if type == .emoji, queryStart != text.endIndex {
            guard let scalar = text[queryStart].unicodeScalars.first,
                  alphanumericCharacterSet.contains(scalar) else {
                return false
            }
        }
        return true
    }
    if maxIndex < text.endIndex {
        return text[maxIndex].isWhitespace
    }
    return true
}

public func textInputStateContextQueryRangeAndType(
    _ inputState: ChatTextInputState,
    includeContext: Bool = true
) -> (Range<String.Index>, PossibleContextQueryTypes, Range<String.Index>?)? {
    let inputText = inputState.inputText
    guard !inputText.isEmpty else {
        return nil
    }

    if includeContext, let request = contextRequestRanges(in: inputText) {
        return (request.address, [.contextRequest], request.query)
    }

    let utf16 = inputText.utf16
    let utf16Count = utf16.count
    let clampedLower = min(max(0, inputState.selectionRange.lowerBound), utf16Count)
    let clampedUpper = min(max(0, inputState.selectionRange.upperBound), utf16Count)
    let maxUtfIndex = utf16.index(utf16.startIndex, offsetBy: clampedLower)
    guard let maxIndex = maxUtfIndex.samePosition(in: inputText), maxIndex != inputText.startIndex else {
        return nil
    }

    if let commandQueryRange = TelegramCommandAutocomplete.queryRange(in: inputText, cursorUTF16Offset: inputState.selectionRange.lowerBound) {
        return (commandQueryRange, [.command], nil)
    }

    if clampedLower < clampedUpper {
        let upperUtfIndex = utf16.index(utf16.startIndex, offsetBy: clampedUpper)
        if let upperIndex = upperUtfIndex.samePosition(in: inputText),
           isSingleEmojiSelection(inputText[maxIndex ..< upperIndex]) {
            return (maxIndex ..< upperIndex, [.swapEmoji], nil)
        }
    }

    var index = inputText.index(before: maxIndex)
    if substringContainsOnlyEmoji(inputText[index ..< maxIndex]) {
        let types: PossibleContextQueryTypes = index == inputText.startIndex ? [.swapEmoji, .stickers] : [.swapEmoji]
        return (index ..< maxIndex, types, nil)
    }

    var possibleQueryRange: Range<String.Index>?
    var possibleTypes: PossibleContextQueryTypes = [.command, .mention, .emoji, .hashtag, .emojiFast]
    var definedType = false

    for _ in 0 ..< 20 {
        let character = inputText[index]
        if let firstScalar = character.unicodeScalars.first, !contextQueryCharacterSet.contains(firstScalar) {
            possibleTypes = []
        } else if let trigger = triggerType(for: character, at: index, startIndex: inputText.startIndex) {
            let triggerIndex = index
            possibleTypes = possibleTypes.intersection([trigger])
            definedType = true
            index = inputText.index(after: triggerIndex)
            possibleQueryRange = index ..< maxIndex
            if !possibleTypes.isEmpty,
               !isTriggerValid(in: inputText, triggerIndex: triggerIndex, queryStart: index, maxIndex: maxIndex, type: possibleTypes) {
                possibleTypes = []
            }
            break
        }

        if index == inputText.startIndex {
            break
        }
        index = inputText.index(before: index)
        possibleQueryRange = index ..< maxIndex
    }

    if !hasNonLetterCharacter(inputText) {
        possibleTypes = possibleTypes.intersection([.emojiFast])
        definedType = true
        possibleQueryRange = index ..< maxIndex
    }

    if let possibleQueryRange, definedType, !possibleTypes.isEmpty {
        return (possibleQueryRange, possibleTypes, nil)
    }
    return nil
}

public func inputContextQueryForChatPresentationIntefaceState(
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
    if possibleTypes == [.hashtag] {
        return .hashtag(query)
    }
    if possibleTypes == [.mention] {
        let isAtStart = inputState.inputText.startIndex == inputState.inputText.index(before: possibleQueryRange.lowerBound)
        return .mention(query: query, includeRecent: isAtStart && chatPresentationInterfaceState.state == .normal)
    }
    if possibleTypes == [.command] {
        return .command(query)
    }
    if possibleTypes == [.contextRequest], let additionalStringRange {
        return .contextRequest(addressName: query, query: String(inputState.inputText[additionalStringRange]))
    }
    if possibleTypes.contains(.stickers) {
        return inputState.isFirstAnimatedEmoji(query) ? .none : .stickers(query.basicEmoji.0)
    }
    if possibleTypes == [.emoji] {
        return .emoji(query, firstWord: hasNonLetterCharacter(query))
    }
    if possibleTypes == [.emojiFast] {
        return .emoji(query, firstWord: true)
    }
    return .none
}
