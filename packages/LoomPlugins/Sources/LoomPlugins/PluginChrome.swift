import Foundation
import LoomCompilerXPC
import LoomApp
import LoomUI

public struct LoomPluginChromeInsets: Equatable {
    public var top: CGFloat
    public var leading: CGFloat
    public var trailing: CGFloat
    public var bottom: CGFloat
    public var collapsed: Bool

    public static let tabBarBottom: CGFloat = 64
    public static let none = LoomPluginChromeInsets(top: 0, leading: 0, trailing: 0, bottom: 0, collapsed: false)

    var value: Value {
        .record(["top": .double(Double(top)), "leading": .double(Double(leading)), "trailing": .double(Double(trailing)),
                 "bottom": .double(Double(bottom)), "collapsed": .bool(collapsed)])
    }
}

extension LoomUIContext {
    static func withNatives(theme: LoomTheme, localize: @escaping (String) -> String) -> LoomUIContext {
        var context = LoomUIContext(theme: theme, localize: localize)
        LoomSandboxNatives.installed.apply(to: &context)
        return context
    }
}

public struct LoomPluginChromeControl: Equatable {
    public let id: String
    public let symbol: String
    public let label: String

    public init(id: String, symbol: String, label: String) { self.id = id; self.symbol = symbol; self.label = label }
}

public final class LoomPluginFloatingChrome {
    public static let band: CGFloat = 52
    public static let control: CGFloat = 32
    public static let margin: CGFloat = 10
    public static let gap: CGFloat = 8
    static let collapseWidth: CGFloat = 420

    let page: LoomApplicationPage
    var host: any LoomPageView { page.platformView }
    private let badgePage: LoomApplicationPage
    public var badge: any LoomPageView { badgePage.platformView }
    public private(set) var leading: [LoomPluginChromeControl] = []
    public private(set) var trailing: [LoomPluginChromeControl] = []
    public private(set) var buttons: [String: LoomApplicationPage] = [:]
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
        page = LoomPluginInterface.overlay(theme: theme)
        badgePage = LoomPluginInterface.page("plugin.floatingBadge", theme: theme, state: [
            "name": .string(name), "icon": .string(icon)
        ], size: CGSize(width: 120, height: Self.control), localize: localize, images: images)
        nameWidth = min(180, ceil(LoomTextMetrics.width(name, font: .init(size: 12, weight: "semibold"))))
        badge.backgroundToken = "clear"
        badgePage.onEvent = { [weak self] action, _ in if action == "details" { self?.onAction?("details") } }
        host.addSubview(badge)
        setControls(leading: leading, trailing: trailing)
    }

    func setUpdate(_ version: Value) {
        badgePage.set(["update": version])
        badge.updateNow()
    }

    func setControls(leading: [LoomPluginChromeControl], trailing: [LoomPluginChromeControl]) {
        let wanted = leading + trailing
        for (id, button) in buttons where !wanted.contains(where: { $0.id == id }) { button.platformView.removeFromSuperview(); buttons[id] = nil }
        for control in wanted {
            let button = buttons[control.id] ?? {
                let button = LoomPluginInterface.page("plugin.floatingButton", theme: theme, state: [:],
                                                      size: CGSize(width: Self.control, height: Self.control), localize: localize, natives: true)
                button.platformView.backgroundToken = "clear"
                let id = control.id
                button.onEvent = { [weak self] action, _ in if action == "tap" { self?.onAction?(id) } }
                host.addSubview(button.platformView)
                buttons[id] = button
                return button
            }()
            button.set(["symbol": .string(control.symbol), "label": .string(control.label)])
            button.platformView.updateNow()
        }
        self.leading = leading; self.trailing = trailing
        if lastWidth > 0 { layout(width: lastWidth, leadingObstruction: lastObstruction) }
    }

    func retheme(_ theme: LoomTheme) {
        self.theme = theme
        for page in [page, badgePage] { page.update(context: LoomUIContext(theme: theme, localize: localize), themeOnly: true) }
        let context = LoomUIContext.withNatives(theme: theme, localize: localize)
        for button in buttons.values { button.update(context: context, themeOnly: true) }
    }

    @discardableResult
    func layout(width: CGFloat, leadingObstruction: CGFloat) -> LoomPluginChromeInsets {
        lastWidth = width
        lastObstruction = leadingObstruction
        let top = (Self.band - Self.control) / 2
        var x = max(Self.margin, leadingObstruction > 0 ? leadingObstruction + Self.gap : 0)
        for control in leading {
            buttons[control.id]?.platformView.frame = CGRect(x: x, y: top, width: Self.control, height: Self.control)
            x += Self.control + Self.gap
        }
        let leadingInset = leading.isEmpty ? (leadingObstruction > 0 ? x : 0) : x
        let controlsWidth = CGFloat(trailing.count) * (Self.control + Self.gap)
        let full = nameWidth + 44
        let collapsed = width < Self.collapseWidth || full + controlsWidth > width * 0.45
        let badgeWidth = collapsed ? Self.control : full
        var right = width - Self.margin - badgeWidth
        badgePage.set(["collapsed": .bool(collapsed)])
        badge.frame = CGRect(x: max(leadingInset, right), y: top, width: badgeWidth, height: Self.control)
        for control in trailing.reversed() {
            right -= Self.gap + Self.control
            buttons[control.id]?.platformView.frame = CGRect(x: max(leadingInset, right), y: top, width: Self.control, height: Self.control)
        }
        badge.updateNow()
        for button in buttons.values { button.platformView.updateNow() }
        insets = LoomPluginChromeInsets(top: Self.band, leading: leadingInset, trailing: max(0, width - right + Self.gap), bottom: 0,
                                        collapsed: collapsed)
        return insets
    }

    var controlFrames: [CGRect] {
        ([badgePage] + Array(buttons.values)).compactMap { page in
            let view: any LoomPageView = page.platformView
            guard !view.isHiddenOrHasHiddenAncestor, view.window != nil else { return nil }
            return view.convert(view.bounds, to: nil)
        }
    }
}
