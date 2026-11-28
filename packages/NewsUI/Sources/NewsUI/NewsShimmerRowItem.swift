import Cocoa
import TGUIKit
import TelegramTheme
import Localization

struct NewsShimmerMetrics {
    let headerHeight: CGFloat
    let lineHeight: CGFloat
    let nameWidth: CGFloat
    let rowHeight: CGFloat

    init() {
        let nameLayout = TextViewLayout(.initialize(string: "Channel Name News", color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        nameLayout.measure(width: .greatestFiniteMagnitude)
        let textLayout = TextViewLayout(.initialize(string: "A\nA\nA", color: theme.colors.text, font: .normal(theme.fontSize)), maximumNumberOfLines: 3)
        textLayout.measure(width: .greatestFiniteMagnitude)

        self.headerHeight = max(NewsPostRowItem.avatarSize, nameLayout.layoutSize.height)
        self.lineHeight = textLayout.layoutSize.height / 3
        self.nameWidth = nameLayout.layoutSize.width
        self.rowHeight = headerHeight + 4 + textLayout.layoutSize.height + NewsPostRowItem.verticalInset * 2
    }
}

final class NewsShimmerRowItem: TableRowItem {
    private let rowHeight: CGFloat
    let fills: Bool

    init(_ initialSize: NSSize, stableId: AnyHashable, fills: Bool) {
        self.rowHeight = NewsShimmerMetrics().rowHeight
        self.fills = fills
        super.init(initialSize, stableId: stableId)
    }

    override var height: CGFloat {
        if fills {
            return max(remainingTableHeight(for: self) - (table?.contentInsets.top ?? 0), rowHeight)
        }
        return rowHeight
    }

    override var instantlyResize: Bool {
        return true
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func viewClass() -> AnyClass {
        return NewsShimmerRowView.self
    }

    override var accessibilityLabel: String? {
        return strings().voiceOverCommonLoading
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }
}

final class NewsShimmerView: View {
    private let shimmer = ShimmerEffectView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        shimmer.isEventLess = true
        addSubview(shimmer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(size: NSSize) {
        let frame = size.bounds.insetBy(dx: min(.borderSize, size.width / 2), dy: 0)
        let contentSize = frame.size
        shimmer.frame = frame
        shimmer.updateAbsoluteRect(contentSize.bounds, within: contentSize)
        shimmer.update(backgroundColor: theme.colors.background, foregroundColor: theme.colors.grayBackground, shimmeringColor: theme.colors.background.withAlphaComponent(0.4), shapes: shapes(for: contentSize, metrics: NewsShimmerMetrics()), horizontal: false, size: contentSize)
    }

    private func shapes(for size: NSSize, metrics: NewsShimmerMetrics) -> [ShimmerEffectView.Shape] {
        let inset = NewsPostRowItem.horizontalInset
        let top = NewsPostRowItem.verticalInset
        let avatarSize = NewsPostRowItem.avatarSize
        let diameter: CGFloat = 10
        let maxX = size.width - inset

        var shapes: [ShimmerEffectView.Shape] = []

        func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
            let width = min(width, maxX - x)
            if width >= diameter {
                shapes.append(.roundedRectLine(startPoint: NSMakePoint(x, y), width: width, diameter: diameter))
            }
        }

        var y: CGFloat = 0
        while y < size.height {
            let headerY = y + top
            shapes.append(.circle(NSMakeRect(inset, headerY + floor((metrics.headerHeight - avatarSize) / 2), avatarSize, avatarSize)))

            let nameX = inset + avatarSize + 6
            line(nameX, headerY + floor((metrics.headerHeight - diameter) / 2), metrics.nameWidth)

            let textY = headerY + metrics.headerHeight + 4
            let textWidth = maxX - inset
            for i in 0 ..< 3 {
                let width = i == 2 ? floor(textWidth * 0.6) : textWidth
                line(inset, textY + CGFloat(i) * metrics.lineHeight + floor((metrics.lineHeight - diameter) / 2), width)
            }

            y += metrics.rowHeight
        }
        return shapes
    }
}

private final class NewsShimmerRowView: TableRowView {
    private let shimmerView = NewsShimmerView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(shimmerView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        shimmerView.frame = bounds
        shimmerView.update(size: bounds.size)
    }
}
