import Foundation
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import Strings

public extension PlatformEventKind {
    private static let loomKinds: [PlatformEventKind: LoomEventKind] = [
        .mouseDown: .primaryDown, .mouseDragged: .primaryDragged, .mouseUp: .primaryUp, .rightMouseDown: .secondaryDown, .rightMouseDragged: .secondaryDragged,
        .rightMouseUp: .secondaryUp, .otherMouseDown: .otherDown, .otherMouseDragged: .otherDragged, .otherMouseUp: .otherUp, .mouseMoved: .moved,
        .mouseEntered: .entered, .mouseExited: .exited, .pressure: .pressure, .scroll: .scroll, .swipe: .swipe, .magnify: .magnify, .rotate: .rotate,
        .keyDown: .keyDown, .keyUp: .keyUp, .modifiersChanged: .modifiersChanged,
    ]
    private static let platformKinds = Dictionary(uniqueKeysWithValues: loomKinds.map { ($1, $0) })

    var loomKind: LoomEventKind { Self.loomKinds[self] ?? .other }
    init(_ kind: LoomEventKind) { self = Self.platformKinds[kind] ?? .other }
}

private extension KeyboardKey {
    var routed: UInt16 { self == .All ? LoomWindowRouter.anyKey : rawValue }
    func leavesMenu(with modifiers: PlatformModifierFlags) -> Bool { modifiers.contains(.option) || !modifiers.isEmpty && ![.C, .Tab, .UpArrow, .DownArrow].contains(self) }
}

private func closingMenu(_ result: KeyHandlerResult) -> KeyHandlerResult {
    if result == .invoked { LoomMenuPresenter.closeAll() }
    return result
}

public extension HandlerWindow {
    var inLiveSwiping: Bool { router.isSwiping }
    func refocus() { applyResponder() }
    func guardNavigationSwipe(_ blocks: @escaping (HandlerWindow) -> Bool) { blocksSwipe = { ($0 as? HandlerWindow).map(blocks) == true } }
    func removeAllHandlers(for object: AnyObject) { router.removeAll(of: object) }

    func set(_ kind: PlatformEventKind, with owner: AnyObject, priority: HandlerPriority = .low, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult) {
        router.setPointer(kind.loomKind, with: owner, priority: priority) { $0.platformEvent.map(handler) ?? .rejected }
    }

    func remove(_ kind: PlatformEventKind, of owner: AnyObject) { router.removePointer(kind.loomKind, of: owner) }

    func set(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags?, with owner: AnyObject, priority: HandlerPriority = .low, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult) {
        let handler = modifiers.map(key.leavesMenu) == true ? { closingMenu(handler($0)) } : handler
        router.setKey(key.routed, with: owner, priority: priority, modifiers: modifiers.map { LoomModifierFlags(rawValue: $0.rawValue) }) { $0.platformEvent.map(handler) ?? .rejected }
    }

    func remove(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags? = nil, of owner: AnyObject) {
        router.removeKey(key.routed, of: owner, modifiers: modifiers.map { LoomModifierFlags(rawValue: $0.rawValue) })
    }

    func set(responder: @escaping () -> LoomFocusTarget?, with object: AnyObject?, priority: HandlerPriority, ignoreKeys: [KeyboardKey] = []) {
        guard let object else { return }
        router.setResponder(with: object, priority: priority, ignoring: LoomWindowRouter.movementKeys.union(ignoreKeys.map(\.rawValue)), responder)
    }

    func set(copyHandler: @escaping () -> Void, with owner: AnyObject) { router.setCopy(with: owner, copyHandler) }

    func set(shortcut command: String, with object: AnyObject, priority: HandlerPriority = .low, handler: @escaping (PlatformInputEvent?) -> KeyHandlerResult) {
        router.setShortcut(command, with: object, priority: priority) { closingMenu(handler($0?.platformEvent)) }
    }

    func remove(shortcut command: String, object: AnyObject) { router.removeShortcut(command, of: object) }

    @discardableResult func perform(shortcut command: String, event: PlatformInputEvent? = nil) -> KeyHandlerResult {
        router.perform(shortcut: command, event: event?.loomEvent)
    }
}
