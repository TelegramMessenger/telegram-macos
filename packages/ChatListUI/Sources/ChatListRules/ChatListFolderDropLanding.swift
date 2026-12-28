import Foundation
import TelegramRust

package struct ChatListFolderDropLanding {
    package let scales: [CGFloat]
    package let offsets: [CGFloat]
    package let backdrops: [CGRect]
}

package func chatListFolderDropLanding(
    frames: [CGRect], parts: [[CGRect]], bounds: CGRect, point: CGPoint, horizontal: Bool, hovered: Int?
) -> ChatListFolderDropLanding? {
    guard frames.count == parts.count else { return nil }
    var input: [Double] = [
        Double(bounds.origin.x), Double(bounds.origin.y), Double(bounds.size.width), Double(bounds.size.height),
        Double(point.x), Double(point.y), horizontal ? 1 : 0, hovered.map(Double.init) ?? -1, Double(frames.count)
    ]
    input.reserveCapacity(9 + frames.count * 5 + parts.reduce(0) { $0 + $1.count * 4 })
    for (frame, rowParts) in zip(frames, parts) {
        input.append(contentsOf: [
            Double(frame.origin.x), Double(frame.origin.y), Double(frame.size.width), Double(frame.size.height),
            Double(rowParts.count)
        ])
        for rect in rowParts {
            input.append(contentsOf: [Double(rect.origin.x), Double(rect.origin.y), Double(rect.size.width), Double(rect.size.height)])
        }
    }
    var output = [Double](repeating: 0, count: max(1, frames.count * 6))
    guard telegram_drop_target_landing(0, &input, input.count * 8, &output, frames.count * 48) == TELEGRAM_RUST_DONE else {
        return nil
    }
    var scales: [CGFloat] = [], offsets: [CGFloat] = [], backdrops: [CGRect] = []
    scales.reserveCapacity(frames.count); offsets.reserveCapacity(frames.count); backdrops.reserveCapacity(frames.count)
    for i in 0..<frames.count {
        let base = i * 6
        scales.append(CGFloat(output[base]))
        offsets.append(CGFloat(output[base + 1]))
        backdrops.append(CGRect(origin: CGPoint(x: output[base + 2], y: output[base + 3]), size: CGSize(width: output[base + 4], height: output[base + 5])))
    }
    return ChatListFolderDropLanding(scales: scales, offsets: offsets, backdrops: backdrops)
}
