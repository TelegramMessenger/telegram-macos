import Foundation

package struct StoryStripLayout {
    package let count: Int
    package let focus: Range<Int>
    package let size: CGSize
    package let progress: CGFloat
    package let scale: CGFloat

    package init(count: Int, total: Int, compact: Int, hasAccount: Bool, size: CGSize, progress: CGFloat, scale: CGFloat) {
        (self.count, self.size, self.progress, self.scale) = (count, size, progress, scale)
        focus = compact < total ? 1 ..< (1 + min(3, compact)) : hasAccount && total > 3 ? 1 ..< 4 : 0 ..< min(3, total)
    }

    package var width: CGFloat {
        guard count > 0 else { return size.width }
        let last = frame(count - 1)
        return max(size.width, last.origin.x + last.size.width + 10)
    }

    package func frame(_ index: Int) -> CGRect { frame(index, at: progress) }

    package func avatar(in frame: CGRect) -> CGRect {
        let side = frame.size.width - 6 + (1 - progress) * (scale == 1 ? 2 : 1)
        return CGRect(origin: CGPoint(x: floored((frame.size.width - side) / 2), y: floored(3 - (1 - progress) * 0.5)), size: CGSize(width: side, height: side))
    }

    package func visible(in viewport: CGRect) -> Range<Int> {
        let shown = (0 ..< count).filter { Self.overlap(viewport, frame($0, at: 1)) }
        return shown.first.flatMap { first in shown.last.map { max(0, first - 1) ..< min(count, $0 + 2) } } ?? 0 ..< count
    }

    private func frame(_ index: Int, at progress: CGFloat) -> CGRect {
        let width = 24 + 26 * progress, height = 24 + 42 * progress, gap = max(10, (size.width - 50 * CGFloat(count)) / CGFloat(count + 1))
        let factor = focus.contains(index) ? 1 : 1 - (1 - progress) / 2
        let x: CGFloat
        if index < focus.lowerBound {
            x = CGFloat(index) * width + gap * CGFloat(index + 1)
        } else {
            let relative = CGFloat(index - focus.lowerBound)
            let collapsed = (1 - progress) * (relative * width + 13 - relative * width / 2)
            let expanded = (CGFloat(index) * width + gap * CGFloat(index + 1)) * progress
            x = collapsed + expanded - gap * CGFloat(max(0, index - focus.upperBound)) * (1 - progress)
        }
        return CGRect(origin: CGPoint(x: floored(x), y: floored((size.height - height * factor) / 2)), size: CGSize(width: floored(width * factor), height: floored(height * factor)))
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        a.origin.x < b.origin.x + b.size.width && b.origin.x < a.origin.x + a.size.width && a.origin.y < b.origin.y + b.size.height && b.origin.y < a.origin.y + a.size.height
    }

    private func floored(_ value: CGFloat) -> CGFloat { (value * scale).rounded(.down) / scale }
}
