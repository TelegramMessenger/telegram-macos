import Foundation

package struct ButtonRowLayout {
    package enum Alignment { case justify, left, center, right }

    package let height, spacing, padding: CGFloat
    private let minimumPadding: CGFloat
    private let limit: Int

    package init(height: CGFloat, spacing: CGFloat, limit: Int, padding: CGFloat, minimumPadding: CGFloat) {
        self.height = height
        self.spacing = spacing
        self.limit = max(1, limit)
        self.padding = padding
        self.minimumPadding = minimumPadding
    }

    package func pack<Attachment>(
        count: Int, alignment: Alignment, width: CGFloat, isRTL: Bool,
        style: (Int) -> (isLink: Bool, badgeReserve: CGFloat),
        measure: (Int, CGFloat, CGFloat) -> (attachment: Attachment, width: CGFloat, truncated: Bool)
    ) -> (attachments: [Attachment], frames: [CGRect], totalHeight: CGFloat) {
        guard count > 0, width > 0 else { return ([], [], 0) }
        var attachments = [Attachment]()
        var frames = [CGRect](repeating: CGRect(), count: count)
        var y: CGFloat = 0

        func measureButton(_ index: Int, within available: CGFloat) -> CGFloat {
            let (isLink, reserve) = style(index)
            func fit(_ inset: CGFloat) -> (attachment: Attachment, width: CGFloat, truncated: Bool) {
                let extra = 2 * max(0, reserve - inset)
                let result = measure(index, max(0, available - extra), inset)
                return (result.attachment, min(available, result.width + extra), result.truncated)
            }
            let inset = isLink ? 0 : padding
            var result = fit(inset)
            if result.truncated, minimumPadding < inset { result = fit(minimumPadding) }
            attachments.append(result.attachment)
            return result.width
        }

        if alignment == .justify {
            for start in stride(from: 0, to: count, by: limit) {
                let length = min(count - start, limit)
                let gaps = CGFloat(length - 1)
                let gap = gaps == 0 ? 0 : min(spacing, width / gaps)
                let cell = max(0, (width - gap * gaps) / CGFloat(length))
                for offset in 0..<length {
                    let index = start + offset
                    _ = measureButton(index, within: cell)
                    let column = isRTL ? length - 1 - offset : offset
                    frames[index] = NSMakeRect(CGFloat(column) * (cell + gap), y, cell, height)
                }
                y += height + spacing
            }
        } else {
            func place(_ row: Range<Int>) {
                let rowWidth = row.reduce(CGFloat.zero) { $0 + frames[$1].size.width } + CGFloat(row.count - 1) * spacing
                let slack = max(0, width - rowWidth)
                var x: CGFloat
                switch alignment {
                case .left: x = isRTL ? slack : 0
                case .right: x = isRTL ? 0 : slack
                case .center: x = slack / 2
                case .justify: x = 0
                }
                for offset in 0..<row.count {
                    let index = isRTL ? row.upperBound - 1 - offset : row.lowerBound + offset
                    frames[index].origin = NSMakePoint(x, y)
                    x += frames[index].size.width + spacing
                }
                y += height + spacing
            }
            var start = 0
            var used: CGFloat = 0
            for index in 0..<count {
                let cell = measureButton(index, within: width)
                if start < index, index - start >= limit || used + spacing + cell > width {
                    place(start..<index)
                    start = index
                }
                used = start == index ? cell : used + spacing + cell
                frames[index].size = NSMakeSize(cell, height)
            }
            place(start..<count)
        }
        return (attachments, frames, max(0, y - spacing))
    }

    package static func nearestIndex(to point: CGPoint, in frames: [CGRect]) -> Int? {
        var best = frames.indices.first
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, rect) in frames.enumerated() {
            let x = point.x - rect.origin.x
            let y = point.y - rect.origin.y
            if x >= 0, x < rect.size.width, y >= 0, y < rect.size.height { return index }
            let dx = max(-x, 0, x - rect.size.width)
            let dy = max(-y, 0, y - rect.size.height)
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                best = index
                bestDistance = distance
            }
        }
        return best
    }
}
