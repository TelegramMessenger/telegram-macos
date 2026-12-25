import Foundation
import TelegramTheme
import LoomCore
import LoomUI
import NewsRules

struct NewsShimmerMetrics {
    let headerHeight: CGFloat
    let lineHeight: CGFloat
    let nameWidth: CGFloat
    let rowHeight: CGFloat
    let layout: NewsRowMeasurement.Geometry

    init() {
        let nameSize = LoomCoreTextBackend.Label("Channel Name News", font: .medium(.text)).layout(width: .greatestFiniteMagnitude, lineLimit: 1)?.size ?? .zero
        let bodySize = LoomCoreTextBackend.Label("A\nA\nA", font: .normal(theme.fontSize)).layout(width: .greatestFiniteMagnitude, lineLimit: 3)?.size ?? .zero

        self.headerHeight = max(NewsPostRowItem.avatarSize, nameSize.height)
        self.lineHeight = bodySize.height / 3
        self.nameWidth = nameSize.width
        layout = NewsRowMeasurement.compactLayout(header: headerHeight, line: lineHeight)
        self.rowHeight = NewsRowMeasurement.compactHeight(header: headerHeight, body: bodySize.height, hasFile: false, thumbnail: false, layout: layout)
    }

    func skeleton(width: CGFloat, height: CGFloat) -> Value {
        return .record([
            "width": .double(Double(width)),
            "height": .double(Double(height)),
            "inset": .double(Double(layout.inset)),
            "top": .double(Double(layout.padding)),
            "avatar": .double(Double(NewsPostRowItem.avatarSize)),
            "header": .double(Double(headerHeight)),
            "line": .double(Double(lineHeight)),
            "name": .double(Double(nameWidth)),
            "step": .double(Double(rowHeight)),
        ])
    }
}

final class NewsShimmerRowItem: NewsRow {
    let metrics: NewsShimmerMetrics
    let fills: Bool
    var hostedRemainingHeight: CGFloat?

    init(_ initialSize: NSSize, stableId: AnyHashable, fills: Bool) {
        self.metrics = NewsShimmerMetrics()
        self.fills = fills
        super.init(initialSize, stableId: stableId)
    }

    override var height: CGFloat {
        fills ? NewsRowMeasurement.shimmerHeight(row: metrics.rowHeight, available: hostedRemainingHeight ?? initialSize.height) : metrics.rowHeight
    }
}
