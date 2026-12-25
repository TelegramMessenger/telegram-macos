import Foundation
import PlatformServices

public protocol WindowsDisplaySource: AnyObject {
    func currentMonitors() -> [WindowsMonitor]
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public typealias WindowsScreens = PlatformScreensStore<WindowsDisplayLayout>

public extension PlatformScreensStore where Layout == WindowsDisplayLayout {
    convenience init(source: WindowsDisplaySource, windows: WindowsWindowSource? = nil) {
        self.init(initial: WindowsDisplayLayout([]), readLayout: { WindowsDisplayLayout(source.currentMonitors()) }, readWindow: { number, layout in
            windows.flatMap { source in PlatformWindowInfo.lookup(number: number, read: source.window, handle: \.window.handle) { $0.info(in: layout) } }
        }, observeChanges: source.observeDisplayChanges)
    }
}
