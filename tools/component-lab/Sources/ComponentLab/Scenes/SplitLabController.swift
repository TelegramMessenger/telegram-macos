import AppKit
import ColorPalette
import TGUIKit

enum SplitLabRole: Int {
    case sidebar, left, middle, right, trailing, trailing2

    func colors(_ p: ColorPalette) -> (NSColor, NSColor) {
        switch self {
        case .sidebar: return (p.grayBackground, p.accent)
        case .left: return (p.background, p.redUI)
        case .middle: return (p.listBackground, p.greenUI)
        case .right: return (p.accent, p.background)
        case .trailing: return (p.greenUI, p.text)
        case .trailing2: return (p.redUI, p.text)
        }
    }

    func decorate(_ view: NSView, palette: ColorPalette) {
        let (fill, mark) = colors(palette)
        view.wantsLayer = true
        view.layer?.backgroundColor = fill.cgColor
        view.autoresizesSubviews = true
        let w = view.frame.width, h = view.frame.height
        let marks: [(NSRect, NSView.AutoresizingMask)] = [
            (NSRect(x: 6, y: 6, width: 12, height: 12), [.maxXMargin, .maxYMargin]),
            (NSRect(x: w - 18, y: h - 18, width: 12, height: 12), [.minXMargin, .minYMargin]),
            (NSRect(x: 0, y: 59, width: w, height: 2), [.width, .maxYMargin]),
        ]
        for (rect, mask) in marks {
            let m = NSView(frame: rect)
            m.wantsLayer = true
            m.layer?.backgroundColor = mark.cgColor
            m.autoresizingMask = mask
            view.addSubview(m)
        }
    }
}

final class SplitLabController: ViewController {
    let role: SplitLabRole
    let palette: ColorPalette

    init(role: SplitLabRole, palette: ColorPalette, width: CGFloat, height: CGFloat) {
        self.role = role
        self.palette = palette
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        role.decorate(view, palette: palette)
    }
}
