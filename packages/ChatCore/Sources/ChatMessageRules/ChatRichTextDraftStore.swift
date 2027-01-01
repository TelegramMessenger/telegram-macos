import Foundation

package struct ChatRichTextDraftKey: Hashable {
    package let accountId: Int64
    package let peerId: Int64
    package let threadId: Int64?
    package let isWelcome: Bool
    package var isCustomEditor: Bool = false
    package var isWithoutHistory: Bool = false
    package var assistantConversation: Int32?

    package init(accountId: Int64, peerId: Int64, threadId: Int64?, isWelcome: Bool, isCustomEditor: Bool = false, isWithoutHistory: Bool = false, assistantConversation: Int32? = nil) {
        self.accountId = accountId
        self.peerId = peerId
        self.threadId = threadId
        self.isWelcome = isWelcome
        self.isCustomEditor = isCustomEditor
        self.isWithoutHistory = isWithoutHistory
        self.assistantConversation = assistantConversation
    }
}

package struct ChatRichTextDraftRevision {
    fileprivate let isCurrent: () -> Bool
    package var isValid: Bool { isCurrent() }
}

package final class ChatRichTextDraftStore<Value: Equatable, Origin: AnyObject> {
    private let lock = NSLock()
    private var values: [ChatRichTextDraftKey: Value] = [:]
    private var origins: [ChatRichTextDraftKey: Origin] = [:]
    private var revisions: [ChatRichTextDraftKey: Int] = [:]

    package init() {}

    package func value(for key: ChatRichTextDraftKey) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    package func entry(for key: ChatRichTextDraftKey) -> (value: Value, origin: Origin?)? {
        lock.lock()
        defer { lock.unlock() }
        guard let value = values[key] else { return nil }
        return (value, origins[key])
    }

    @discardableResult
    package func set(_ value: Value?, for key: ChatRichTextDraftKey, origin: Origin? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let origin = value == nil ? nil : origin
        guard values[key] != value || origins[key] !== origin else { return false }
        values[key] = value
        origins[key] = origin
        revisions[key, default: 0] += 1
        return true
    }

    package func captureRevision(for key: ChatRichTextDraftKey) -> ChatRichTextDraftRevision {
        let captured = revision(for: key)
        return ChatRichTextDraftRevision { self.revision(for: key) == captured }
    }

    private func revision(for key: ChatRichTextDraftKey) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return revisions[key, default: 0]
    }
}
