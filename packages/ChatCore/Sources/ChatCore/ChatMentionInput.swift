import ChatInputText
import TelegramCore
import SwiftSignalKit
import TelegramUtils

public final class ChatContextQuerySubscription {
    public private(set) var current: ChatPresentationInputQuery?
    private var subscription: MetaDisposable?

    public init() {}

    deinit { cancel() }

    public func cancel() {
        subscription?.dispose()
        subscription = nil
        current = nil
    }

    public func subscribe(_ query: ChatContextQueryResult?, apply: @escaping (ChatContextQueryUpdate) -> Void) {
        guard let (input, updates) = query else { return }
        cancel()
        current = input
        let pending = MetaDisposable()
        subscription = pending
        pending.set((updates |> deliverOnMainQueue).start(next: apply))
    }
}

extension ChatTextInputState {
    public func replacingMention(with peer: EngineRawPeer) -> ChatTextInputState? {
        guard let (range, types, _) = textInputStateContextQueryRangeAndType(self, includeContext: false), types.contains(.mention) else { return nil }
        let address = peer.addressName
        let name = address ?? peer.compactDisplayTitle
        let start = inputText.utf16.distance(from: inputText.startIndex, to: range.lowerBound) - (address == nil ? 1 : 0)
        guard start >= 0, start <= selectionRange.upperBound else { return nil }
        let marks: [ChatTextInputAttribute] = address == nil ? [.uid(0 ..< name.utf16.count, peer.id.id._internalGetInt64Value())] : []
        let mention = Updated_ChatTextInputState(string: name + " ", attributes: marks)
        return textInputState().inserting(mention, replacing: start ..< selectionRange.upperBound).textInputState()
    }
}
