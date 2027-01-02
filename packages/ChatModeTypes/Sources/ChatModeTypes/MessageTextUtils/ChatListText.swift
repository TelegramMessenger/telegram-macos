public let chatListServiceInk = "chatListService"

func chatListMediaLabelLength(_ text: String, caption: String) -> Int {
    if caption.isEmpty { return text.utf16.count }
    guard text != caption, text.hasSuffix(caption) else { return 0 }
    return text.utf16.count - caption.utf16.count
}
