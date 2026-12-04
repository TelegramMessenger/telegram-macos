public struct TelegramPasskey {
    public let id: String
    let name: String
    let date: Int32
    let emojiId: Int64?

    public init(id: String, name: String, date: Int32, emojiId: Int64?) {
        self.id = id
        self.name = name
        self.date = date
        self.emojiId = emojiId
    }
}
