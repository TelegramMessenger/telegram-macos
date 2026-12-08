struct StatusItemFixture {
    let file: (customEmojiText: String?, stickerText: String?)
    let clear: Bool
    let media = "sticker:1:inline"
    var selected: Bool { clear }
    let locked = false
    var custom: Bool { file.stickerText == nil }
}
