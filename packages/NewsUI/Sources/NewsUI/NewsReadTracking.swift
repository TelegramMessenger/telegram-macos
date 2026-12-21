import CoreGraphics
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import PlatformServices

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

    func update(visible: (() -> NewsFeedRows.Visible?)?, activity: Bool = false) {
        let active = visible != nil && Platform.current.application.isActive && self.context.window.isKeyWindow && self.context.window.occlusionState.contains(.visible)
        self.tracker.setIsActive(active)
        guard active, let current = visible?() else { return }
        if activity {
            self.tracker.reportUserActivity()
        }
        let viewport = current.viewport
        var entries: [MessageReadMetricsTracker.VisibleMessageEntry] = []
        func add(_ id: MessageId, of row: NewsPostRowItem, top: CGFloat, bottom: CGFloat, height: CGFloat, ranges: [Range<CGFloat>]) {
            entries.append(.init(
                messageId: id,
                visibleTopPx: top,
                visibleBottomPx: bottom,
                postHeightPx: height,
                viewportHeightPx: viewport.height,
                attribution: row.post.attribution(for: id),
                visibleRanges: ranges
            ))
        }
        for (item, frame) in current.rows {
            guard let row = item as? NewsPostRowItem, !row.isLeaving else { continue }
            let visible = frame.intersection(viewport)
            guard !visible.isNull, visible.height > 0 else { continue }
            let top = max(0, visible.minY - frame.minY)
            let bottom = min(frame.height, visible.maxY - frame.minY)
            if row.post.albumMessages.count > 1 {
                let rowViewport = visible.offsetBy(dx: -frame.minX, dy: -frame.minY)
                let metrics = row.albumReadMetrics(viewport: rowViewport)
                for message in row.post.albumMessages where message.id.namespace == Namespaces.Message.Cloud {
                    guard let geometry = metrics[message.id] else { continue }
                    let ranges = geometry.visibleRanges
                    add(message.id, of: row, top: ranges.first?.lowerBound ?? 0, bottom: ranges.last?.upperBound ?? 0, height: geometry.fullHeight, ranges: ranges)
                }
            } else {
                let id = row.post.messageId
                guard id.namespace == Namespaces.Message.Cloud else { continue }
                add(id, of: row, top: top, bottom: bottom, height: row.fullHeightForReadMetrics, ranges: row.rangesForReadMetrics(top: top, bottom: bottom))
            }
        }
        self.tracker.updateVisibleMessages(entries)
    }
}
