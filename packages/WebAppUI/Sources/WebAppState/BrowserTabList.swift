package struct BrowserTabList: Equatable {
    package var tabs: [BrowserTabData] = []
    package var fullscreen: Bool = false
    package var shakeId: String = ""
    package var shakeSeq: Int = 0
    package var themeVersion: Int = 0
    package var pageReadyIds: Set<String> = []
    package var faviconVersion: Int = 0

    package init(tabs: [BrowserTabData] = []) {
        self.tabs = tabs
    }

    package var selected: BrowserTabData? { tabs.first(where: { $0.selected }) }

    package func withNewTab(_ data: BrowserTabData.Data, unique: BrowserTabData.Unique, external: WebpageModalState?) -> (BrowserTabList, BrowserTabData?) {
        var next = self
        for i in next.tabs.indices { next.tabs[i].selected = false }
        if let index = next.tabs.firstIndex(where: { $0.unique == unique }) {
            next.tabs[index].selected = true
            return (next, nil)
        }
        let tab = BrowserTabData(index: next.tabs.count, unique: unique, data: data, external: external, selected: true)
        next.tabs.append(tab)
        return (next, tab)
    }

    package mutating func select(_ unique: BrowserTabData.Unique) {
        for i in tabs.indices { tabs[i].selected = tabs[i].unique == unique }
    }

    package mutating func select(index: Int) {
        guard tabs.indices.contains(index) else { return }
        for i in tabs.indices { tabs[i].selected = i == index }
    }

    package mutating func setLoading(_ unique: BrowserTabData.Unique, _ loadingState: BrowserTabData.LoadingState) {
        if let index = tabs.firstIndex(where: { $0.unique == unique }) { tabs[index].loadingState = loadingState }
    }

    package mutating func setExternal(_ unique: BrowserTabData.Unique, _ external: WebpageModalState) {
        guard let index = tabs.firstIndex(where: { $0.unique == unique }) else { return }
        if tabs[index].external?.favicon !== external.favicon { faviconVersion += 1 }
        tabs[index].external = external
    }

    package mutating func close(_ unique: BrowserTabData.Unique, id: String) {
        if let index = tabs.firstIndex(where: { $0.unique == unique }) {
            let wasSelected = tabs.remove(at: index).selected
            let selectedIndex = index == tabs.count ? tabs.count - 1 : index
            for i in tabs.indices {
                tabs[i].index = i
                if wasSelected { tabs[i].selected = selectedIndex == i }
            }
        }
        pageReadyIds.remove(id)
    }
}
