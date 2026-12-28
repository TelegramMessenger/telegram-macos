import BrowserFind
import LoomCore
import LoomUI
import PlatformServices

final class WebPageSlot: LoomSlotView {
    private let updated: (any LoomMediaSlot, LoomTheme, Bool) -> Void

    init?(_ view: PlatformWebView, updated: @escaping (any LoomMediaSlot, LoomTheme, Bool) -> Void) {
        guard let host = view.host as? LoomHost else { return nil }
        self.updated = updated
        super.init(host, opacity: true)
    }

    override func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) { updated(element, theme, animated) }
}

final class WebPageFindTarget: BrowserPageFindTarget {
    private let view: () -> PlatformWebView?

    init(_ view: @escaping () -> PlatformWebView?) { self.view = view }

    var isPageFindAvailable: Bool { view()?.canFind == true }

    func find(_ query: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard let view = view() else { return completion(false) }
        view.find(query, backwards: backwards, completion: completion)
    }
}
