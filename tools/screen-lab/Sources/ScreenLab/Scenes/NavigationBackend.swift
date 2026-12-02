import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import TelegramTheme
import TGUIKit

enum NavigationBackendScreenScene {
    static let modalEnvironment = LoomUIEnvironment {
        let context = LabLoom.context(theme)
        context.libraries.implementAction("ui.done") { arguments, call in
            guard let view = call.origin as? NSView else { return }
            LoomScreenController.owner(of: view)?.finish(arguments.first ?? .null)
        }
        return context
    }

    static func makeNavigation(in window: Window) -> MajorNavigationController {
        MajorNavigationController(BenchRoot.self, BenchRoot(), window)
    }

    static func check(_ name: String, _ check: () -> Bool) -> Bool {
        let result = check()
        print("navigation \(name): \(result ? "ok" : "FAIL")")
        return result
    }

    static func withNavigation(in window: Window, _ check: (MajorNavigationController) -> Bool) -> Bool {
        let navigation = makeNavigation(in: window)
        let content = View(frame: NSRect(origin: .zero, size: window.contentLayoutRect.size))
        window.contentView = content
        navigation.loadViewIfNeeded(content.bounds)
        content.addSubview(navigation.view)
        window.orderFrontRegardless()
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        defer {
            navigation.viewWillDisappear(false)
            window.orderOut(nil)
            window.contentView = nil
        }
        return check(navigation)
    }

    static func checkStories() -> Bool {
        Bootstrap.install()
        let window = Window(contentRect: NSRect(x: -14000, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        return check("stories") {
            withNavigation(in: window) { navigation in
                let libraries = LoomTelegramLibraries.registry()
                var closeRequests = 0
                libraries.implementSource("storyViewer.state") { _, _, update in
                    update(.record([
                        "ready": .bool(true), "viewportWidth": .int(900), "viewportHeight": .int(700),
                        "contentX": .int(270), "contentY": .int(20), "contentWidth": .int(360), "contentHeight": .int(660),
                        "storyBottom": .int(680), "isTextEmpty": .bool(true),
                    ]))
                    return {}
                }
                libraries.implementAction("storyViewer.prepareClose") { _, _ in closeRequests += 1 }
                guard let overlay = LoomScreens.make(.bundled(id: "stories.viewer", bundle: LabLoom.bundle("StoriesUI")),
                                                      environment: modalEnvironment, account: nil, libraries: libraries,
                                                      meta: ["fullScreen": .bool(true)]) as? LoomModalController else { return false }
                let page = ViewController()
                page.readyOnce()
                navigation.push(page, true, style: .push)
                guard navigation.controller === page, navigation.isLocked else { return false }
                showModal(with: overlay, for: window, isOverlay: true, animated: false)
                defer { closeAllModals(window: window) }
                guard Measure.spin(until: { hasModals(window) && !navigation.isLocked }), navigation.controller === page,
                      overlay.screen.handle("escape"),
                      Measure.spin(until: { !hasModals(window) }), closeRequests == 1, navigation.controller === page else { return false }
                navigation.back(animated: false)
                return navigation.stackCount == 1
            }
        }
    }
}
