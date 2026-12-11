import AppKit
import LoomCore

extension LoomRecord {
    fileprivate func points(_ key: String, signed: Bool = false) -> CGFloat? {
        let value: Double
        switch self[key] {
        case let .int(points): value = Double(points)
        case let .double(points): value = points
        default: return nil
        }
        guard value.isFinite, signed || value >= 0 else { return nil }
        return CGFloat(value)
    }
}

struct SidebarSearchLayout: Equatable {
    enum Mode: String { case visible, hidden, pull }
    let mode: Mode
    let height: CGFloat
    let cornerRadius: CGFloat
    let contentTop: CGFloat
    let top: CGFloat
    let bottom: CGFloat
    let leading: CGFloat
    let trailing: CGFloat
    let width: CGFloat?
    let minWidth: CGFloat

    init(meta: LoomRecord) {
        mode = meta["searchMode"]?.asString.flatMap(Mode.init(rawValue:)) ?? .visible
        height = meta.points("searchHeight") ?? 30
        cornerRadius = meta.points("searchCornerRadius") ?? 15
        contentTop = meta.points("sidebarContentInsetTop") ?? 50
        top = meta.points("searchInsetTop") ?? 0
        bottom = meta.points("searchInsetBottom") ?? 10
        leading = meta.points("searchInsetLeading") ?? 10
        trailing = meta.points("searchInsetTrailing") ?? 10
        width = meta.points("searchWidth")
        minWidth = meta.points("searchMinWidth") ?? 0
    }

    func fraction(focused: Bool, pull: CGFloat) -> CGFloat {
        if focused || mode == .visible { return 1 }
        return mode == .pull ? min(1, max(0, pull)) : 0
    }

    func rowHeight(fraction: CGFloat) -> CGFloat {
        (top + height + bottom) * fraction
    }

    func frame(width available: CGFloat, y: CGFloat, leadingReserve: CGFloat, trailingReserve: CGFloat, fraction: CGFloat) -> CGRect {
        let x = max(leading, leadingReserve)
        let availableWidth = max(0, available - x - max(trailing, trailingReserve))
        let fieldWidth = min(availableWidth, max(minWidth, width ?? availableWidth))
        return CGRect(x: x, y: y + top * fraction, width: fieldWidth, height: height * fraction)
    }
}

struct SidebarHeaderLayout: Equatable {
    let alignment: String?
    let offsetX: CGFloat
    let offsetY: CGFloat
    let buttonSize: CGFloat
    let buttonTrailing: CGFloat

    init(meta: LoomRecord) {
        alignment = meta["titleAlignment"]?.asString
        offsetX = meta.points("titleOffsetX", signed: true) ?? 0
        offsetY = meta.points("titleOffsetY", signed: true) ?? 0
        buttonSize = meta.points("headerButtonSize") ?? 30
        buttonTrailing = meta.points("headerButtonTrailing") ?? 14
    }

    func titleFrame(_ frame: CGRect, leading: CGFloat, trailing: CGFloat) -> CGRect {
        let end = max(leading, trailing - frame.width)
        var rect = frame
        switch alignment {
        case "leading": rect.origin.x = leading
        case "center": rect.origin.x = (leading + end) / 2
        case "trailing": rect.origin.x = end
        default: break
        }
        return rect.offsetBy(dx: offsetX, dy: offsetY)
    }
}

struct SidebarContainerInsets: Equatable {
    let top: CGFloat?
    let bottom: CGFloat?
    let leading: CGFloat?
    let trailing: CGFloat?

    init(meta: LoomRecord) {
        top = meta.points("sidebarInsetTop")
        bottom = meta.points("sidebarInsetBottom")
        leading = meta.points("sidebarInsetLeading")
        trailing = meta.points("sidebarInsetTrailing")
    }

    func resolve(single: Bool, folders: Bool, rtl: Bool) -> NSEdgeInsets {
        let inset: CGFloat = single && folders ? 8 : 0
        return NSEdgeInsets(top: top ?? inset, left: (rtl ? trailing : leading) ?? inset,
                            bottom: bottom ?? inset, right: (rtl ? leading : trailing) ?? inset)
    }
}
