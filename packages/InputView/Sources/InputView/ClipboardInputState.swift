import Foundation
import Postbox
import PlatformServices

public func copyToClipboard(_ input: ChatTextInputState) -> Void {
    let pb = Platform.current.pasteboard
    pb.clearContents()
    pb.declareTypes([PlatformPasteboardType("TelegramTextPboardType"), .string])

    let encoder = AdaptedPostboxEncoder()
    let encoded = try? encoder.encode(input)
    
    if let data = encoded {
        pb.setData(data, forType: PlatformPasteboardType("TelegramTextPboardType"))
        pb.setString(input.inputText, forType: .string)
    }
}
public func copyRichTextToClipboard(_ input: ChatTextInputState) -> Bool {
    let whole = ChatTextInputState(inputText: input.inputText, selectionRange: 0 ..< input.inputText.utf16.count, attributes: input.attributes)
    return copyToClipboard(whole, rtf: chatTextInputCopyText(chatInputStateText(input.inputText, attributes: input.attributes)))
}

public func copyToClipboard(_ input: ChatTextInputState, rtf text: NSAttributedString) -> Bool {
    guard !text.string.isEmpty else { return false }
    let pb = Platform.current.pasteboard
    pb.clearContents()
    let rtf = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    pb.declareTypes([.rtf, PlatformPasteboardType("TelegramTextPboardType")])
    if let data = try? AdaptedPostboxEncoder().encode(input) {
        pb.setData(data, forType: PlatformPasteboardType("TelegramTextPboardType"))
    }
    guard let rtf else { return false }
    pb.setData(rtf, forType: .rtf)
    pb.setString(text.string, forType: .string)
    return true
}
