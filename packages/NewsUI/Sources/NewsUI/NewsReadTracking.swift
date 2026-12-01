import Cocoa
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TGUIKit

final class NewsReadTracking {
    private let context: any AccountContextProtocol
    private let service: any NewsFeedService
    private let tracker: MessageReadMetricsTracker
    private let subscription = MetaDisposable()
    private var pending: [TelegramMessageReadMetric] = []
    private var timer: SwiftSignalKit.Timer?

    init(context: any AccountContextProtocol, service: any NewsFeedService, surface: EngineFeedSurface) {
        self.context = context
        self.service = service
        self.tracker = MessageReadMetricsTracker(surface: surface)
        self.subscription.set(self.tracker.completedMetrics.start(next: { [weak self] metric in
            guard let self else { return }
            self.pending.append(metric)
            if self.timer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 2, repeat: false, completion: { [weak self] in
                    self?.flush()
                }, queue: .mainQueue())
                self.timer = timer
                timer.start()
            }
        }))
    }

    deinit {
        self.subscription.dispose()
        self.timer?.invalidate()
    }

    func finish() {
        self.tracker.finalizeAll()
        self.flush()
    }

    private func flush() {
        self.timer?.invalidate()
        self.timer = nil
        let metricsByPeer = Dictionary(grouping: self.pending, by: { $0.messageId.peerId })
        self.pending.removeAll()
        for (peerId, metrics) in metricsByPeer {
            _ = self.service.reportReadMetrics(peerId: peerId, metrics: metrics).startStandalone()
        }
    }

    func update(table: TableView?, activity: Bool = false) {
        let active = table != nil && NSApp.isActive && self.context.window.isKeyWindow && self.context.window.occlusionState.contains(.visible)
        self.tracker.setIsActive(active)
        guard active, let table else { return }
        if activity {
            self.tracker.reportUserActivity()
        }
        let inset = table.contentInsets.top
        let viewport = CGRect(x: 0, y: table.documentOffset.y + inset, width: table.frame.width, height: max(0, table.frame.height - inset))
        var entries: [MessageReadMetricsTracker.VisibleMessageEntry] = []
        table.enumerateVisibleItems { item in
            guard let row = item as? NewsPostRowItem, !row.isLeaving else { return true }
            let frame = table.rectOf(item: row)
            let visible = frame.intersection(viewport)
            guard !visible.isNull, visible.height > 0 else { return true }
            let top = max(0, visible.minY - frame.minY)
            let bottom = min(frame.height, visible.maxY - frame.minY)
            if row.post.albumMessages.count > 1 {
                let rowViewport = visible.offsetBy(dx: -frame.minX, dy: -frame.minY)
                let metrics = row.albumReadMetrics(viewport: rowViewport)
                for message in row.post.albumMessages where message.id.namespace == Namespaces.Message.Cloud {
                    guard let geometry = metrics[message.id] else { continue }
                    entries.append(.init(
                        messageId: message.id,
                        visibleTopPx: geometry.visibleRanges.first?.lowerBound ?? 0,
                        visibleBottomPx: geometry.visibleRanges.last?.upperBound ?? 0,
                        postHeightPx: geometry.fullHeight,
                        viewportHeightPx: viewport.height,
                        attribution: row.post.attribution(for: message.id),
                        visibleRanges: geometry.visibleRanges
                    ))
                }
            } else {
                let id = row.post.messageId
                guard id.namespace == Namespaces.Message.Cloud else { return true }
                entries.append(.init(
                    messageId: id,
                    visibleTopPx: top,
                    visibleBottomPx: bottom,
                    postHeightPx: row.fullHeightForReadMetrics,
                    viewportHeightPx: viewport.height,
                    attribution: row.post.attribution(for: id),
                    visibleRanges: row.rangesForReadMetrics(top: top, bottom: bottom)
                ))
            }
            return true
        }
        self.tracker.updateVisibleMessages(entries)
    }
}
