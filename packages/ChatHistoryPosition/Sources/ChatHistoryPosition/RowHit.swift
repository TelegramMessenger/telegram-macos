public struct RowHit: Hashable {
    public var key: RowKey
    public var index: Int
    public var topPx: Px
    public var heightPx: Px
    public var flags: RowFlags
    public var order: HistoryOrder

    public var bottomPx: Px { topPx + heightPx }
}
