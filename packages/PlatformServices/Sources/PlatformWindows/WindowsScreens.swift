import Foundation
import PlatformServices

public protocol WindowsDisplaySource: AnyObject {
    func currentMonitors() -> [WindowsMonitor]
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public typealias WindowsScreens = PlatformScreensStore<WindowsDisplayLayout>

public extension PlatformScreensStore where Layout == WindowsDisplayLayout {
    convenience init(source: WindowsDisplaySource, windows: WindowsWindowSource? = nil) {
        self.init(
            initial: WindowsDisplayLayout([]),
            readLayout: { WindowsDisplayLayout(source.currentMonitors()) },
            readScreens: { $0.screens },
            readWindow: { number, layout in windows?.info(number: number, in: layout) },
            observeChanges: source.observeDisplayChanges
        )
    }

    func screen(for window: WindowsRect) -> PlatformScreen? {
        currentLayout().screen(for: window)
    }

    func frame(of window: WindowsRect) -> CGRect? {
        currentLayout().frame(of: window)
    }
}
