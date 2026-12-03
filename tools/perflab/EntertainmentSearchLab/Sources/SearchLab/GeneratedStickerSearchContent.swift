func stickerSearchHasResults(_ table: TableView) -> Bool {
    var hasResults = false
    table.enumerateItems(with: { item in
        if item is StickerPackPanelRowItem {
            hasResults = true
            return false
        }
        return true
    })
    return hasResults
}

