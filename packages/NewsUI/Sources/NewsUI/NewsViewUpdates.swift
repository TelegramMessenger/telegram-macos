import Foundation
import QuartzCore
import LoomUI

final class NewsViewUpdates {
    static let shared = NewsViewUpdates()
    private static let order = 1_000_000
    private static let commitKey = "news.updates"

    private final class Pending {
        weak var view: LoomView?

        init(_ view: LoomView) {
            self.view = view
        }
    }

    private var pending: [ObjectIdentifier: Pending] = [:]

    static func joinRunLoopCommit() {
        CATransaction.setValue(true, forKey: commitKey)
    }
    private var observer: CFRunLoopObserver?

    func request(_ view: LoomView?) {
        guard let view else { return }
        pending[ObjectIdentifier(view)] = Pending(view)
        guard observer == nil else { return }
        let created = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, NewsViewUpdates.order) { [weak self] _, _ in
            self?.flush()
        }
        observer = created
        CFRunLoopAddObserver(CFRunLoopGetMain(), created, .commonModes)
    }

    private func flush() {
        observer = nil
        let views = pending.values.compactMap(\.view)
        pending.removeAll()
        if views.contains(where: \.hasPendingUpdate) { NewsViewUpdates.joinRunLoopCommit() }
        for view in views where view.hasPendingUpdate {
            newsJumpNote("coalesced layout")
            NewsFeedTrace.section("layout") { view.updateNow() }
        }
    }
}
