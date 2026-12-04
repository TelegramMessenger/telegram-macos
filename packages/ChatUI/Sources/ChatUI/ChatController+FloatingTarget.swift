import Cocoa
import TGUIKit
import Postbox
import ChatHistoryModel

public struct ChatFloatingMessageTarget {
    public let message: Message
    public let rect: NSRect
    public let view: NSView
    public let overlay: NSView?
    public let cornerRadius: CGFloat
    public let behind: NSView?
    public let makeShape: (() -> CALayer?)?
    public let shape: CGPath?
}

extension ChatController {
    public func floatingMessageTarget(atWindowPoint windowPoint: NSPoint) -> ChatFloatingMessageTarget? {
        guard isLoaded(), mode.customChatContents == nil, let window = view.window, let overlay = window.contentView else {
            return nil
        }
        return genericView.loomHistoryList?.list.floatingMessageTarget(atWindowPoint: windowPoint, overlay: overlay)
    }
}

enum ChatFloatingTargetShape {
    static let bubbleOutset: CGFloat = 2.5
    static let mainRadius: CGFloat = 16
    static let auxiliaryRadius: CGFloat = 8
    static let tailWidth: CGFloat = 6

    struct Radii: Equatable {
        var topLeft: CGFloat
        var topRight: CGFloat
        var bottomLeft: CGFloat
        var bottomRight: CGFloat
        var tail: Bool
    }

    static func neighbors(_ itemType: ChatItemType) -> (above: Bool, below: Bool) {
        switch itemType {
        case let .Short(_, _, header):
            return (header == .short, true)
        case let .Full(_, _, header):
            return (header == .short, false)
        }
    }

    static func radii(incoming: Bool, above: Bool, below: Bool) -> Radii {
        let main = mainRadius
        let aux = auxiliaryRadius
        var result: Radii
        switch (above, below) {
        case (true, true):
            result = Radii(topLeft: main, topRight: aux, bottomLeft: main, bottomRight: aux, tail: false)
        case (false, true):
            result = Radii(topLeft: main, topRight: main, bottomLeft: main, bottomRight: aux, tail: false)
        case (true, false):
            result = Radii(topLeft: main, topRight: aux, bottomLeft: main, bottomRight: main, tail: true)
        case (false, false):
            result = Radii(topLeft: main, topRight: main, bottomLeft: main, bottomRight: main, tail: true)
        }
        if incoming {
            result = Radii(topLeft: result.topRight, topRight: result.topLeft, bottomLeft: result.bottomRight, bottomRight: result.bottomLeft, tail: result.tail)
        }
        return result
    }

    static func bubblePath(size: CGSize, radii: Radii, incoming: Bool, outset: CGFloat) -> CGPath {
        let width = size.width
        let height = size.height
        let body = width - tailWidth
        let limit = min(body, height) / 2
        let tl = min(radii.topLeft + outset, limit)
        let tr = min(radii.topRight + outset, limit)
        let bl = min(radii.bottomLeft + outset, limit)
        let br = min(radii.bottomRight + outset, limit)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: tl))
        path.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: tl, y: 0), radius: tl)
        path.addLine(to: CGPoint(x: body - tr, y: 0))
        path.addArc(tangent1End: CGPoint(x: body, y: 0), tangent2End: CGPoint(x: body, y: tr), radius: tr)
        if radii.tail {
            let neck = max(tr, height - 8.5 - outset)
            path.addLine(to: CGPoint(x: body, y: neck))
            path.addQuadCurve(to: CGPoint(x: width, y: height), control: CGPoint(x: body + 0.5, y: height - 1))
            path.addLine(to: CGPoint(x: max(bl, body - 10), y: height))
        } else {
            path.addLine(to: CGPoint(x: body, y: height - br))
            path.addArc(tangent1End: CGPoint(x: body, y: height), tangent2End: CGPoint(x: body - br, y: height), radius: br)
        }
        path.addLine(to: CGPoint(x: bl, y: height))
        path.addArc(tangent1End: CGPoint(x: 0, y: height), tangent2End: CGPoint(x: 0, y: height - bl), radius: bl)
        path.closeSubpath()
        guard incoming else { return path }
        var mirror = CGAffineTransform(translationX: width, y: 0).scaledBy(x: -1, y: 1)
        return path.copy(using: &mirror) ?? path
    }
}

extension ChatLoomHistoryList {
    func floatingMessageTarget(atWindowPoint point: NSPoint, overlay: NSView) -> ChatFloatingMessageTarget? {
        guard let view = loomView else { return nil }
        let local = view.convert(point, from: nil)
        guard view.visibleRect.contains(local),
              let hit = realizedRow(at: local),
              let item = item(for: hit.key) as? ChatHistoryMessageRow else { return nil }

        let origin = CGPoint(x: hit.rect.minX + drawnOffset(hit.key), y: hit.rect.minY)
        var message = item.messages.last ?? item.message
        var rect = hit.rect.insetBy(dx: 8, dy: 2)
        var radius: CGFloat = 10
        var shape: CGPath?
        let bubble = item.isBubbled ? item.drawnBubbleFrame(rowWidth: hit.rect.width) : .zero
        if item.isBubbled, bubble.width > 0, bubble.height > 0 {
            let outset = ChatFloatingTargetShape.bubbleOutset
            rect = bubble.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -outset, dy: -outset)
            radius = ChatFloatingTargetShape.mainRadius + outset
            if item.hasBubble {
                let neighbors = ChatFloatingTargetShape.neighbors(item.itemType)
                let radii = ChatFloatingTargetShape.radii(incoming: item.isIncoming, above: neighbors.above, below: neighbors.below)
                shape = ChatFloatingTargetShape.bubblePath(size: rect.size, radii: radii, incoming: item.isIncoming, outset: outset)
            }
        }
        if item.messages.count > 1 {
            let cellPoint = CGPoint(x: local.x - origin.x, y: local.y - origin.y)
            if let cell = drawnVisualRegion(key: hit.key, local: cellPoint),
               let id = cell.message, let member = item.messages.first(where: { $0.id == id }) {
                message = member
                rect = cell.frame.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: -2)
                radius = 8
                shape = nil
            }
        }
        guard let message else { return nil }
        let visible = view.visibleRect
        var clipped = rect.intersection(visible)
        guard !clipped.isEmpty else { return nil }
        if shape != nil, visible.contains(rect.insetBy(dx: ChatFloatingTargetShape.bubbleOutset, dy: ChatFloatingTargetShape.bubbleOutset)) {
            clipped = rect
        } else if clipped != rect {
            shape = nil
        }
        return ChatFloatingMessageTarget(message: message, rect: view.convert(clipped, to: nil), view: view, overlay: overlay, cornerRadius: radius, behind: nil, makeShape: nil, shape: shape)
    }
}
