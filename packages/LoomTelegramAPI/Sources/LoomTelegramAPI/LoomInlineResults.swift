public struct LoomInlineQuery: Hashable {
    public let bot: Int64
    public let chat: Int64
    public let text: String
    public let offset: String

    public init(bot: Int64, chat: Int64, text: String, offset: String = "") {
        (self.bot, self.chat, self.text, self.offset) = (bot, chat, text, offset)
    }

    public func next(_ offset: String?) -> Self? {
        guard let offset, !offset.isEmpty, offset != self.offset else { return nil }
        return Self(bot: bot, chat: chat, text: text, offset: offset)
    }
}

public struct LoomInlineResults<Attachment> {
    public struct Page {
        public let ids: [String]
        public let next: LoomInlineQuery?
        public let attachment: Attachment

        public init(ids: [String], next: LoomInlineQuery?, attachment: Attachment) {
            (self.ids, self.next, self.attachment) = (ids, next, attachment)
        }
    }

    public let request: (LoomInlineQuery, @escaping (Page?) -> Void, @escaping () -> Void) -> () -> Void

    public init(request: @escaping (LoomInlineQuery, @escaping (Page?) -> Void, @escaping () -> Void) -> () -> Void) {
        self.request = request
    }

    public static func mock(_ pages: [LoomInlineQuery: Page]) -> Self {
        Self { query, update, complete in
            update(pages[query])
            complete()
            return {}
        }
    }
}
