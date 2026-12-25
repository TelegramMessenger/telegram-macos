import SwiftSignalKit

public struct ChatListFocusSelection: Equatable {
    private let excluding: Bool
    private let peerIds: Set<Int64>

    public init(excluding: Bool, peerIds: Set<Int64>) {
        self.excluding = excluding
        self.peerIds = peerIds
    }

    func includes(peerId: Int64) -> Bool {
        peerIds.contains(peerId) != excluding
    }
}

public struct ChatListFocusHooks {
    let selection: (Int64) -> Signal<ChatListFocusSelection?, NoError>

    public init(selection: @escaping (Int64) -> Signal<ChatListFocusSelection?, NoError> = { _ in .single(nil) }) {
        self.selection = selection
    }

    public private(set) static var shared = ChatListFocusHooks()

    public static func install(_ hooks: ChatListFocusHooks) {
        shared = hooks
    }
}
