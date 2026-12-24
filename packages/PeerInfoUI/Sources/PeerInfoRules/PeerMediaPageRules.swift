public func peerMediaBasicActions<Item>(_ items: [Item], selectedCount: Int, canDelete: (Item) -> Bool, canForward: (Item) -> Bool) -> (delete: Bool, forward: Bool) {
    (selectedCount > 0 && items.allSatisfy(canDelete), selectedCount > 0 && items.allSatisfy(canForward))
}

public func peerMediaProfileCanHide<Tab: PeerMediaTab>(searching: Bool, selecting: Bool, mode: Tab?, mediaIsAtTop: Bool) -> Bool {
    !searching && !selecting && (mode != .photoOrVideo || mediaIsAtTop)
}

public func peerMediaProfileUsesRecentOnlineCount(memberCount: Int32?) -> Bool {
    (memberCount ?? 0) > 200
}
