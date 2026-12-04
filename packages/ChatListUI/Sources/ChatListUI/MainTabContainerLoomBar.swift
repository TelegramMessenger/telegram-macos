import AppKit
import TGUIKit
import TelegramContext
import InputDataUI

final class MainTabContainerLoomBar {
    private struct Layout: Equatable {
        let hidden: Bool
        let empty: Bool
    }

    private weak var container: MainTabBarContainer?
    private let root = MainTabContainerPassThroughView(frame: .zero)
    private let parking = MainTabBarAnchorsView(frame: .zero)
    private(set) var anchors: [Control] = []
    private(set) var chrome: MainTabBarChrome?
    private var size: NSSize = .zero
    private var laidOut: Layout?

    var view: NSView {
        return root
    }

    init(container: MainTabBarContainer) {
        self.container = container
        parking.isHidden = true
        root.addSubview(parking)
    }

    private var anchorsHost: NSView {
        return chrome?.anchors ?? parking
    }

    func layout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        transition.updateFrame(view: root, frame: size.bounds)
        parking.frame = size.bounds
        if let chrome {
            transition.updateFrame(view: chrome.view, frame: size.bounds)
            layoutChrome(chrome)
        }
        placeAnchors()
    }

    func inserted(at index: Int) {
        let control = makeAnchor()
        anchors.insert(control, at: min(max(0, index), anchors.count))
        anchorsHost.addSubview(control)
        reload()
    }

    func removed(at index: Int) {
        guard anchors.indices.contains(index) else {
            return
        }
        anchors.remove(at: index).removeFromSuperview()
        reload()
    }

    func replaced(at index: Int) {
        reload()
    }

    func moved(from: Int, to: Int) {
        guard anchors.indices.contains(from), anchors.indices.contains(to), from != to else {
            return
        }
        anchors.insert(anchors.remove(at: from), at: to)
    }

    func reload() {
        guard let container else {
            return
        }
        if let chrome {
            if laidOut != Layout(hidden: container.tabBarHidden, empty: container.tabCount == 0) {
                layoutChrome(chrome)
            } else {
                chrome.model.schedulePush()
            }
        }
        placeAnchors()
    }

    func select(index: Int, count: Int, selectedIndex: Int, currentMatches: Bool) -> Bool {
        return chrome?.select(index: index, count: count, selectedIndex: selectedIndex, currentMatches: currentMatches) ?? false
    }

    func anchorControl(for index: Int) -> Control {
        return anchors[index]
    }

    func installChrome(context: any AccountContextProtocol, menus: MainTabBarMenus?) {
        guard chrome == nil, let container, let environment = (context as? LoomUIContextProviding)?.loomUI,
              let chrome = makeMainTabBarChrome(container: container, context: context, environment: environment, menus: menus) else {
            return
        }
        install(chrome)
    }

    func install(_ chrome: MainTabBarChrome) {
        guard self.chrome == nil else {
            return
        }
        self.chrome = chrome
        chrome.view.frame = size.bounds
        root.addSubview(chrome.view)
        for control in anchors {
            chrome.anchors.addSubview(control)
        }
        parking.removeFromSuperview()
        chrome.itemFramesChanged = { [weak self] frames in
            self?.place(frames)
        }
        layoutChrome(chrome)
        placeAnchors()
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chrome?.model.schedulePush()
    }

    private func layoutChrome(_ chrome: MainTabBarChrome) {
        guard let container else {
            return
        }
        laidOut = Layout(hidden: container.tabBarHidden, empty: container.tabCount == 0)
        chrome.update(size: size)
    }

    private func placeAnchors() {
        guard let container else {
            return
        }
        place(chrome?.itemFrames ?? MainTabBarGeometry.itemFrames(in: size, count: container.tabCount, reorder: container.allowsTabReordering, scale: root.window?.backingScaleFactor ?? System.backingScale))
    }

    private func place(_ frames: [NSRect]) {
        for (control, frame) in zip(anchors, frames) where control.frame != frame {
            control.frame = frame
        }
    }

    private func makeAnchor() -> Control {
        let control = Control(frame: .zero)
        control.isAccessibilityDecorative = true
        control.set(handler: { [weak self] control in
            guard let self, let container = self.container, let index = self.anchors.firstIndex(where: { $0 === control }), index < container.tabCount else {
                return
            }
            container.tab(at: index).longHoverHandler?(control)
        }, for: .RightDown)
        return control
    }
}

final class MainTabContainerPassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === self {
            return nil
        }
        return hit
    }
}
