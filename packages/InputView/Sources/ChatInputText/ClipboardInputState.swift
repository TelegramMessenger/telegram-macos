import Foundation
import PlatformServices
import TelegramCore

public func copyToClipboard(_ input: ChatTextInputState) -> Void {
    guard let data = try? EngineAdaptedPostboxEncoder().encode(input) else { return }
    Platform.current.pasteboard.write([(PlatformPasteboardType("TelegramTextPboardType"), data), (.string, Data(input.inputText.utf8))])
}
public func copyRichTextToClipboard(_ input: ChatTextInputState) -> Bool {
    let whole = ChatTextInputState(inputText: input.inputText, selectionRange: 0 ..< input.inputText.utf16.count, attributes: input.attributes)
    return copyToClipboard(whole, rtf: chatTextInputCopyText(chatInputStateText(input.inputText, attributes: input.attributes)))
}

public func copyToClipboard(_ input: ChatTextInputState, rtf text: NSAttributedString) -> Bool {
    guard !text.string.isEmpty else { return false }
    let pb = Platform.current.pasteboard
    #if canImport(Darwin)
    guard let rtf = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else { return false }
    var contents = [(PlatformPasteboardType.rtf, rtf), (.string, Data(text.string.utf8))]
    if let data = try? EngineAdaptedPostboxEncoder().encode(input) { contents.append((PlatformPasteboardType("TelegramTextPboardType"), data)) }
    pb.write(contents)
    #else
    RichTextCopy(text.string, styles: input.attributes.compactMap(\.copiedStyle)).write(to: pb, telegram: try? EngineAdaptedPostboxEncoder().encode(input))
    #endif
    return true
}

#if !canImport(Darwin)
private extension ChatTextInputAttribute {
    var copiedStyle: (range: Range<Int>, style: RichTextCopy.Style)? {
        switch self {
        case .bold: return (range, .bold)
        case .italic: return (range, .italic)
        case .underline: return (range, .underline)
        case .strikethrough: return (range, .strikethrough)
        case .code: return (range, .code)
        case .pre: return (range, .pre)
        case .quote: return (range, .quote)
        case let .url(_, url): return (range, .link(url))
        case .spoiler, .uid, .animated, .date, .analyticsExcluded: return nil
        }
    }
}
#endif
