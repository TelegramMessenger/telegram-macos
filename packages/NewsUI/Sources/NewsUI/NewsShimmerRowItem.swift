import Cocoa
import TGUIKit
import TelegramTheme
import Localization
import LoomCore
import LoomUI

struct NewsShimmerMetrics {
    let headerHeight: CGFloat
    let lineHeight: CGFloat
    let nameWidth: CGFloat
    let rowHeight: CGFloat

    init() {
        let name = NSAttributedString(string: "Channel Name News", attributes: [.font: NSFont.medium(.text)])
        let body = NSAttributedString(string: "A\nA\nA", attributes: [.font: NSFont.normal(theme.fontSize)])
        let nameSize = TextSystem.shapeAttributedText(name, maxWidth: .greatestFiniteMagnitude, alignment: .leading, lineLimit: 1)?.size ?? .zero
        let bodySize = TextSystem.shapeAttributedText(body, maxWidth: .greatestFiniteMagnitude, alignment: .leading, lineLimit: 3)?.size ?? .zero

        self.headerHeight = max(NewsPostRowItem.avatarSize, nameSize.height)
        self.lineHeight = bodySize.height / 3
        self.nameWidth = nameSize.width
        self.rowHeight = headerHeight + 4 + bodySize.height + NewsPostRowItem.verticalInset * 2
    }

    func skeleton(width: CGFloat, height: CGFloat) -> Value {
        return .record([
            "width": .double(Double(width)),
            "height": .double(Double(height)),
            "inset": .double(Double(NewsPostRowItem.horizontalInset)),
            "top": .double(Double(NewsPostRowItem.verticalInset)),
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

    private var rowHeight: CGFloat {
        return metrics.rowHeight
    }

    override var height: CGFloat {
        if fills {
            return max(hostedRemainingHeight ?? initialSize.height, rowHeight)
        }
        return rowHeight
    }
}
