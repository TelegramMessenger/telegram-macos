import Foundation
import PlatformServices
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit

final class ChatFloatingAvatarSurface {
    struct Placement {
        let node: ChatFloatingAvatarNode
        let frame: NSRect
    }

    static let document = try? LoomScreenSource.bundled(id: "chat.history.floating-avatars", bundle: .module).bundledDocument()

    let view: LoomView
    private var placements: [Placement] = []
    private var bySource: [String: ChatFloatingAvatarNode] = [:]
    private var fading: Set<String> = []
    private var published: [Value] = []
    private var accessibilityObserver: NSObjectProtocol?
    private var press: (source: String, event: PlatformInputEvent)?
    var recycle: ((ChatFloatingAvatarNode) -> Void)?

    convenience init?(frame: NSRect, contentLayer: CALayer? = nil) {
        guard let document = Self.document else { return nil }
        self.init(document: document, frame: frame, contentLayer: contentLayer)
    }

    init(document: Document, frame: NSRect, contentLayer: CALayer? = nil) {
        view = LoomView(document: document, initialState: ["accessibilityEnabled": .bool(Platform.accessibilityTreeEnabled), "followsScroll": .bool(contentLayer != nil)],
                        frame: frame,
                        trust: .app, startsSources: false, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughNonInteractive = true
        view.userInterfaceLayoutDirection = .leftToRight
        view.autoresizingMask = [.width, .height]
        view.hostedLayers = { [weak self] in self?.bySource[$0.style.image] }
        if let contentLayer {
            view.usesWindowPointerForPressTarget = { _ in true }
            view.requiresTopmostPressTarget = { _ in true }
            view.mountRenderedLayers(in: contentLayer)
        }
        view.onWindowChange = { [weak self] change in
            guard let self else { return }
            let scale = self.view.window?.backingScaleFactor ?? System.backingScale
            if case .attachment = change { self.press = nil }
            for node in self.bySource.values {
                node.avatar.updateScale(scale)
            }
        }
        view.onEmit = { [weak self] action, arguments in
            guard let self, let source = arguments.first?.asString, let node = self.bySource[source] else { return }
            switch action {
            case "tap":
                let selecting = node.item?.chatInteraction.presentation.isSelecting == true
                self.view.handle("activateFloatingAvatar", [.string(source), .bool(selecting)])
                Window.lastHandledControlClickTimestamp = PlatformClock.now
            case "select":
                node.item?.chatInteraction.toggleUnderMouseMessage()
            case "open":
                node.item?.openInfo()
            case "press":
                if arguments.dropFirst().first?.isTruthy == true,
                   let event = Platform.current.input.currentEvent, event.kind == .mouseDown, event.hostWindow === self.view.window {
                    self.press = (source, event)
                } else if self.press?.source == source {
                    self.press = nil
                }
            case "hold":
                if let press = self.press, press.source == source { self.presentMenu(for: node, event: press.event, requiresSingleClick: false) }
            case "menu":
                if let event = self.view.menuEvent { self.presentMenu(for: node, event: event) }
            default:
                break
            }
        }
        view.accessibilityHitFallback = { [weak self] point in
            guard let view = self?.view, let window = view.window, let parent = view.superview else { return nil }
            let local = parent.convert(window.convertPoint(fromScreen: point), from: nil)
            if let index = parent.subviews.firstIndex(where: { $0 === view }) {
                for sibling in parent.subviews[..<index].reversed() where !sibling.isHidden && sibling.frame.contains(local) {
                    return sibling.accessibilityHitTest(point)
                }
            }
            return Platform.current.accessibility.exposedAncestor(of: parent)
        }
        accessibilityObserver = NotificationCenter.default.addObserver(forName: Platform.accessibilityTreeChanged, object: nil, queue: .main) { [weak view] _ in
            view?.publish("accessibilityEnabled", .bool(Platform.accessibilityTreeEnabled))
            view?.updateNow()
        }
    }

    deinit {
        if let accessibilityObserver { NotificationCenter.default.removeObserver(accessibilityObserver) }
    }

    var avatars: [ChatFloatingAvatarNode] { placements.map(\.node) }
    var isEmpty: Bool { placements.isEmpty }

    func contains(_ node: ChatFloatingAvatarNode) -> Bool {
        bySource[node.source] === node
    }

    func place(_ active: [Placement]) {
        let wanted = Set(active.map { $0.node.source })
        for placement in active where fading.remove(placement.node.source) != nil {
            placement.node.layer.removeAnimation(forKey: "opacity")
        }
        let retained = placements.filter { fading.contains($0.node.source) }
        let removed = placements.filter { !wanted.contains($0.node.source) && !fading.contains($0.node.source) }
        for placement in removed { unmount(placement.node) }
        placements = retained + active
        for placement in active {
            let node = placement.node
            guard !contains(node) else { continue }
            bySource[node.source] = node
            node.surface = self
        }
        publish()
    }

    private func unmount(_ node: ChatFloatingAvatarNode) {
        bySource[node.source] = nil
        if press?.source == node.source { press = nil }
        fading.remove(node.source)
        node.surface = nil
        node.layer.removeFromSuperlayer()
    }

    func detach(_ node: ChatFloatingAvatarNode, updateImmediately: Bool = true) {
        guard contains(node) else { return }
        unmount(node)
        placements.removeAll { $0.node === node }
        if updateImmediately { publish() }
    }

    func reset() {
        for placement in placements { unmount(placement.node) }
        placements.removeAll()
        publish()
    }

    func remove(_ node: ChatFloatingAvatarNode, animated: Bool) {
        guard contains(node) else { return }
        guard animated else {
            detach(node)
            recycle?(node)
            return
        }
        let source = node.source
        let layer = node.layer
        let from = layer.presentation()?.opacity ?? layer.opacity
        let fades = ChatFloatingAvatarGeometry.run("floatingAvatarLeave", [.double(Double(from))], on: layer, key: "opacity") { [weak self, weak node] in
            guard let self, let node, self.fading.contains(source), self.contains(node) else { return }
            self.detach(node)
            self.recycle?(node)
        }
        if fades {
            fading.insert(source)
        } else {
            detach(node)
            recycle?(node)
        }
    }

    private func publish() {
        let value: [Value] = placements.map { placement in
            let node = placement.node
            return .record([
                "id": .string(node.source),
                "x": .double(Double(placement.frame.minX)),
                "y": .double(Double(placement.frame.minY)),
                "w": .double(Double(placement.frame.width)),
                "h": .double(Double(placement.frame.height)),
                "tip": .string(node.toolTip ?? ""),
                "label": .string(node.accessibilityLabel ?? ""),
                "menu": .bool(node.contextMenu != nil)
            ])
        }
        guard published != value else { return }
        published = value
        view.publish("avatars", .list(value))
        view.updateNow()
    }

    private func presentMenu(for node: ChatFloatingAvatarNode, event: PlatformInputEvent, requiresSingleClick: Bool = true) {
        guard let window = view.window, event.hostWindow === window, !requiresSingleClick || event.clickCount == 1,
              let menu = node.contextMenu?() else { return }
        view.showMenu(menu, event: event)
    }
}
