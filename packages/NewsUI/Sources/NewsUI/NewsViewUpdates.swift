import Foundation; import PlatformServices
import LoomSignalBridge; import LoomUI

final class NewsViewUpdates {
    static let shared = NewsViewUpdates()
    private static let order = 1_000_000

    private final class Pending {
        weak var view: (any LoomPageView)?

        init(_ view: any LoomPageView) {
            self.view = view
        }
    }

    private var pending: [ObjectIdentifier: Pending] = [:]

    static func joinRunLoopCommit() {
        Platform.current.compositor.openImplicit()
    }
    private var flushes = false

    func request(_ view: (any LoomPageView)?) {
        guard let view else { return }
        pending[ObjectIdentifier(view)] = Pending(view)
        guard !flushes else { return }
        flushes = true
        _ = Hosts.current.beforeCommit(order: Self.order, idle: true) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushes = false
        let views = pending.values.compactMap(\.view)
        pending.removeAll()
        if views.contains(where: { $0.hasPendingUpdate }) { NewsViewUpdates.joinRunLoopCommit() }
        for view in views where view.hasPendingUpdate {
            NewsFeedTrace.section("layout") { view.updateNow() }
        }
    }
}
