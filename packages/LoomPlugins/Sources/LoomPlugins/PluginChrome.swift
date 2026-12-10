import AppKit
import LoomCompilerXPC
import LoomCore
import LoomUI

public struct LoomPluginChromeInsets: Equatable {
    public var top: CGFloat
    public var leading: CGFloat
    public var trailing: CGFloat
    public var collapsed: Bool

    public static let none = LoomPluginChromeInsets(top: 0, leading: 0, trailing: 0, collapsed: false)

    var value: Value {
        .record(["top": .double(Double(top)), "leading": .double(Double(leading)), "trailing": .double(Double(trailing)),
                 "bottom": .double(0), "collapsed": .bool(collapsed)])
    }
}

public struct LoomPluginChromeControl: Equatable {
    public let id: String
    public let symbol: String
    public let label: String

    public init(id: String, symbol: String, label: String) {
        self.id = id
        self.symbol = symbol
        self.label = label
    }
}

public final class LoomPluginFloatingChrome {
    public static let band: CGFloat = 52
    public static let control: CGFloat = 32
    public static let margin: CGFloat = 10
    public static let gap: CGFloat = 8
    static let collapseWidth: CGFloat = 420
    static let maximumName: CGFloat = 180

    let host = LoomPluginComposerHostView()
    public let badge: LoomView
    public private(set) var leading: [LoomPluginChromeControl] = []
    public private(set) var trailing: [LoomPluginChromeControl] = []
    public private(set) var buttons: [String: LoomView] = [:]
    var onAction: ((String) -> Void)?
    public private(set) var insets = LoomPluginChromeInsets.none
    private let nameWidth: CGFloat
    private var theme: LoomTheme
    private let localize: (String) -> String
    private var lastWidth: CGFloat = 0
    private var lastObstruction: CGFloat = 0

    init(name: String, icon: String, theme: LoomTheme, leading: [LoomPluginChromeControl], trailing: [LoomPluginChromeControl],
         localize: @escaping (String) -> String, images: LoomImageSource?) {
        self.theme = theme
        self.localize = localize
        let label = localize("Plugins.Provenance") + " · " + name
        badge = LoomPluginInterface.view("plugin.floatingBadge", theme: theme, state: [
            "name": .string(name), "icon": .string(icon), "label": .string(label)
        ], size: NSSize(width: 120, height: Self.control), localize: localize, images: images)
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        nameWidth = min(Self.maximumName, ceil((name as NSString).size(withAttributes: [.font: font]).width))
        badge.backgroundToken = "clear"
        badge.onEmit = { [weak self] action, _ in if action == "details" { self?.onAction?("details") } }
        host.addSubview(badge)
        setControls(leading: leading, trailing: trailing)
    }

    public var back: LoomView? { buttons["back"] }

    func setUpdate(_ version: Value) {
        badge.publish("update", version)
        badge.updateNow()
    }

    func setControls(leading: [LoomPluginChromeControl], trailing: [LoomPluginChromeControl]) {
        let wanted = leading + trailing
        for (id, view) in buttons where !wanted.contains(where: { $0.id == id }) {
            view.removeFromSuperview()
            buttons[id] = nil
        }
        for control in wanted {
            let view: LoomView
            if let existing = buttons[control.id] {
                view = existing
            } else {
                view = LoomPluginInterface.view("plugin.floatingButton", theme: theme, state: [:],
                                                 size: NSSize(width: Self.control, height: Self.control), localize: localize, natives: true)
                view.backgroundToken = "clear"
                let id = control.id
                view.onEmit = { [weak self] action, _ in if action == "tap" { self?.onAction?(id) } }
                host.addSubview(view)
                buttons[control.id] = view
            }
            view.publish("symbol", .string(control.symbol))
            view.publish("label", .string(control.label))
            view.updateNow()
        }
        self.leading = leading
        self.trailing = trailing
        if lastWidth > 0 { layout(width: lastWidth, leadingObstruction: lastObstruction) }
    }

    func retheme(_ theme: LoomTheme) {
        self.theme = theme
        badge.update(theme: LoomUIContext(theme: theme, localize: localize))
        var context = LoomUIContext(theme: theme, localize: localize)
        LoomSandboxNatives.installed.apply(to: &context)
        for view in buttons.values { view.update(theme: context) }
    }

    @discardableResult
    func layout(width: CGFloat, leadingObstruction: CGFloat) -> LoomPluginChromeInsets {
        lastWidth = width
        lastObstruction = leadingObstruction
        let top = (Self.band - Self.control) / 2
        var x = max(Self.margin, leadingObstruction > 0 ? leadingObstruction + Self.gap : 0)
        for control in leading {
            buttons[control.id]?.frame = NSRect(x: x, y: top, width: Self.control, height: Self.control)
            x += Self.control + Self.gap
        }
        let leadingInset = leading.isEmpty ? (leadingObstruction > 0 ? x : 0) : x
        let controlsWidth = CGFloat(trailing.count) * (Self.control + Self.gap)
        let full = nameWidth + 44
        let collapsed = width < Self.collapseWidth || full + controlsWidth > width * 0.45
        let badgeWidth = collapsed ? Self.control : full
        var right = width - Self.margin - badgeWidth
        badge.publish("collapsed", .bool(collapsed))
        badge.frame = NSRect(x: max(leadingInset, right), y: top, width: badgeWidth, height: Self.control)
        for control in trailing.reversed() {
            right -= Self.gap + Self.control
            buttons[control.id]?.frame = NSRect(x: max(leadingInset, right), y: top, width: Self.control, height: Self.control)
        }
        badge.updateNow()
        for view in buttons.values { view.updateNow() }
        insets = LoomPluginChromeInsets(top: Self.band, leading: leadingInset, trailing: max(0, width - right + Self.gap),
                                        collapsed: collapsed)
        return insets
    }

    var controlFrames: [NSRect] {
        ([badge] + Array(buttons.values)).compactMap { view in
            guard !view.isHiddenOrHasHiddenAncestor, view.window != nil else { return nil }
            return view.convert(view.bounds, to: nil)
        }
    }
}
