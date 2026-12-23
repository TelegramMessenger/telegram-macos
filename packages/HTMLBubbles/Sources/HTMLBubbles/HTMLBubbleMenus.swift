import PlatformMac
import LoomCore
import InputDataUI
import Foundation
import WidgetRenderXPC

enum HTMLBubbleMenus {
    static let installed: Void = {
        RemoteWidgetRenderer.presentMenu = { menu, anchor, view, completion in
            present(menu.items, anchor: anchor, view: view, completion: completion)
        }
    }()

    static func trigger(at anchor: CGRect, in view: PlatformHost, input: PlatformInput) -> PlatformInputEvent? {
        guard let window = view.hostWindow else { return nil }
        let point = view.point(CGPoint(x: anchor.minX, y: view.isFlipped ? anchor.maxY : anchor.minY), toHost: nil)
        return input.pointerEvent(.mouseDown, at: point, in: window)
    }

    private static func present(_ items: [WidgetRemoteMenu.Item], anchor: CGRect, view: PlatformHost, completion: @escaping (Int?) -> Void) {
        guard let event = trigger(at: anchor, in: view, input: Platform.current.input) else { completion(nil); return }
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
        let shown = LoomMenuHost.show("ui.options.menu", bundle: LoomMenuHost.bundle, data: .list(facts), event: event, for: view, options: options) { _, args in
            if let index = args.first?.asInt, items.indices.contains(index) { finish(index) }
        }
        if !shown { finish(nil) }
    }
}
