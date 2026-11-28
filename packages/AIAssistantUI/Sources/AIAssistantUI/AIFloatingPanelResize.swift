import AppKit

struct AIFloatingResizeEdges: OptionSet, Equatable {
    let rawValue: Int

    static let left = AIFloatingResizeEdges(rawValue: 1 << 0)
    static let right = AIFloatingResizeEdges(rawValue: 1 << 1)
    static let top = AIFloatingResizeEdges(rawValue: 1 << 2)
    static let bottom = AIFloatingResizeEdges(rawValue: 1 << 3)
}

enum AIFloatingPanelResize {
    static let sizeKey = "ai_floating_panel_size"
    static let minimum = NSSize(width: 320, height: 400)
    static let thickness: CGFloat = 5
    static let corner: CGFloat = 18

    static var storedSize: NSSize {
        get {
            guard let values = UserDefaults.standard.array(forKey: sizeKey) as? [Double], values.count == 2 else {
                return AIFloatingPanelView.size
            }
            return NSSize(width: max(minimum.width, CGFloat(values[0])), height: max(minimum.height, CGFloat(values[1])))
        }
        set {
            UserDefaults.standard.set([Double(newValue.width), Double(newValue.height)], forKey: sizeKey)
        }
    }

    static func fitted(_ size: NSSize, in bounds: NSRect, margin: CGFloat) -> NSSize {
        let maxWidth = max(0, bounds.width - margin * 2)
        let maxHeight = max(0, bounds.height - margin * 2)
        return NSSize(width: min(max(size.width, min(minimum.width, maxWidth)), maxWidth), height: min(max(size.height, min(minimum.height, maxHeight)), maxHeight))
    }

    static func edges(at point: NSPoint, in frame: NSRect, flipped: Bool) -> AIFloatingResizeEdges {
        guard frame.insetBy(dx: -AIFloatingClickPolicy.slack, dy: -AIFloatingClickPolicy.slack).contains(point) else {
            return []
        }
        let fromLeft = point.x - frame.minX
        let fromRight = frame.maxX - point.x
        let fromLow = point.y - frame.minY
        let fromHigh = frame.maxY - point.y
        let horizontal = min(fromLeft, fromRight)
        let vertical = min(fromLow, fromHigh)
        var edges: AIFloatingResizeEdges = []
        if fromLeft < thickness || (fromLeft < corner && vertical < corner) {
            edges.insert(.left)
        } else if fromRight < thickness || (fromRight < corner && vertical < corner) {
            edges.insert(.right)
        }
        if fromLow < thickness || (fromLow < corner && horizontal < corner) {
            edges.insert(flipped ? .top : .bottom)
        } else if fromHigh < thickness || (fromHigh < corner && horizontal < corner) {
            edges.insert(flipped ? .bottom : .top)
        }
        return edges
    }

    static func resized(_ frame: NSRect, edges: AIFloatingResizeEdges, by delta: CGVector, flipped: Bool, bounds: NSRect, margin: CGFloat) -> NSRect {
        let limits = bounds.insetBy(dx: margin, dy: margin)
        let minimumWidth = min(minimum.width, limits.width)
        let minimumHeight = min(minimum.height, limits.height)
        let low: AIFloatingResizeEdges = flipped ? .top : .bottom
        let high: AIFloatingResizeEdges = flipped ? .bottom : .top
        var minX = frame.minX
        var maxX = frame.maxX
        var minY = frame.minY
        var maxY = frame.maxY
        if edges.contains(.left) {
            minX = min(max(frame.minX + delta.dx, limits.minX), frame.maxX - minimumWidth)
        }
        if edges.contains(.right) {
            maxX = max(min(frame.maxX + delta.dx, limits.maxX), frame.minX + minimumWidth)
        }
        if edges.contains(low) {
            minY = min(max(frame.minY + delta.dy, limits.minY), frame.maxY - minimumHeight)
        }
        if edges.contains(high) {
            maxY = max(min(frame.maxY + delta.dy, limits.maxY), frame.minY + minimumHeight)
        }
        return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func cursorRects(in bounds: NSRect, flipped: Bool) -> [(rect: NSRect, edges: AIFloatingResizeEdges)] {
        let t = thickness
        let c = corner
        let low: AIFloatingResizeEdges = flipped ? .top : .bottom
        let high: AIFloatingResizeEdges = flipped ? .bottom : .top
        return [
            (NSRect(x: bounds.minX, y: bounds.minY + c, width: t, height: max(0, bounds.height - c * 2)), [.left]),
            (NSRect(x: bounds.maxX - t, y: bounds.minY + c, width: t, height: max(0, bounds.height - c * 2)), [.right]),
            (NSRect(x: bounds.minX + c, y: bounds.minY, width: max(0, bounds.width - c * 2), height: t), low),
            (NSRect(x: bounds.minX + c, y: bounds.maxY - t, width: max(0, bounds.width - c * 2), height: t), high),
            (NSRect(x: bounds.minX, y: bounds.minY, width: c, height: c), low.union(.left)),
            (NSRect(x: bounds.maxX - c, y: bounds.minY, width: c, height: c), low.union(.right)),
            (NSRect(x: bounds.minX, y: bounds.maxY - c, width: c, height: c), high.union(.left)),
            (NSRect(x: bounds.maxX - c, y: bounds.maxY - c, width: c, height: c), high.union(.right))
        ]
    }

    static func cursor(for edges: AIFloatingResizeEdges) -> NSCursor {
        let horizontal = edges.contains(.left) || edges.contains(.right)
        let vertical = edges.contains(.top) || edges.contains(.bottom)
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch (edges.contains(.left), edges.contains(.right), edges.contains(.top), edges.contains(.bottom)) {
            case (true, _, true, _):
                position = .topLeft
            case (_, true, true, _):
                position = .topRight
            case (true, _, _, true):
                position = .bottomLeft
            case (_, true, _, true):
                position = .bottomRight
            case (true, _, _, _):
                position = .left
            case (_, true, _, _):
                position = .right
            case (_, _, true, _):
                position = .top
            default:
                position = .bottom
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }
        if horizontal && !vertical {
            return .resizeLeftRight
        }
        if vertical && !horizontal {
            return .resizeUpDown
        }
        return .crosshair
    }
}
