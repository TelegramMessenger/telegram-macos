struct ChatUnreadReactionRefresh {
    private var threadId: Int64?
    private var count: Int32 = 0
    private(set) var pending = false

    mutating func update(threadId: Int64?, count: Int32) {
        if self.threadId != threadId || count == 0 || count > self.count {
            pending = count > 0
        }
        self.threadId = threadId
        self.count = count
    }

    mutating func consume(threadId: Int64?, canRead: Bool, hasCandidates: Bool, hasVisibleUnseen: Bool) -> Bool {
        guard pending, self.threadId == threadId, canRead, hasCandidates || hasVisibleUnseen else { return false }
        pending = false
        return !hasVisibleUnseen
    }
}
