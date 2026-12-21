import PlatformMac
import LoomCore
import InputDataUI
import Cocoa
import WidgetRenderXPC

enum HTMLBubbleMenus {
    static let installed: Void = {
        RemoteWidgetRenderer.presentMenu = { menu, anchor, view, completion in
            present(menu.items, anchor: anchor, view: view, event: Platform.current.input.nativeEvent, completion: completion)
        }
    }()

    private static func present(_ items: [WidgetRemoteMenu.Item], anchor: CGRect, view: NSView, event: NSEvent?, completion: @escaping (Int?) -> Void) {
        guard let window = view.window else {
            completion(nil)
            return
        }
        var finished = false
        let finish: (Int?) -> Void = { choice in
            if !finished {
                finished = true
                completion(choice)
            }
        }
        let facts = items.map { item -> Value in
            .record(["kind": .string(item.kind.rawValue), "title": .string(item.title), "enabled": .bool(item.enabled), "selected": .bool(item.selected)])
        }
        var options = LoomMenuHost.Options(betterInside: true)
        options.onClose = {
            DispatchQueue.main.async {
                finish(nil)
            }
        }
        let point = view.convert(CGPoint(x: anchor.minX, y: view.isFlipped ? anchor.maxY : anchor.minY), to: nil)
        guard let anchored = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: event?.timestamp ?? ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
            finish(nil)
            return
        }
        let shown = LoomMenuHost.show("ui.options.menu", bundle: LoomMenuHost.bundle, data: .list(facts), event: anchored, for: view, options: options) { _, args in
            if let index = args.first?.asInt, items.indices.contains(index) { finish(index) }
        }
        if !shown { finish(nil) }
    }
}
