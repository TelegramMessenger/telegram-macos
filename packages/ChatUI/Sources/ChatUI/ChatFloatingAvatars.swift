import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AvatarUI
import TelegramUtils
import TelegramTheme

final class ChatFloatingAvatarScene: ChatLayerSceneView {
    private let containerFlipped: Bool
    private let rootHost: CALayer?
    private var registered: [ObjectIdentifier: ChatFloatingAvatarNode] = [:]
    private var releaseDue: CFTimeInterval = 0
    private var releaseScheduled = false
    var recycle: ((ChatFloatingAvatarNode) -> Void)?

    init(frame frameRect: NSRect, flipped: Bool, rootHost: CALayer? = nil) {
        self.containerFlipped = flipped
        self.rootHost = rootHost
        super.init(frame: frameRect, deferred: true)
        tracksPointer = false
    }

    required init(frame frameRect: NSRect) {
        self.containerFlipped = true
        self.rootHost = nil
        super.init(frame: frameRect, deferred: true)
        tracksPointer = false
    }

    override func hostRootLayer(_ rootLayer: CALayer) {
        if let rootHost {
            rootHost.addSublayer(rootLayer)
        } else {
            super.hostRootLayer(rootLayer)
        }
    }

    override var rootLayerFrame: NSRect {
        rootHost == nil ? bounds : NSRect(origin: .zero, size: bounds.size)
    }

    override var sceneBounds: NSRect {
        guard rootHost != nil, hasLayerContent, let layer else { return bounds }
        return root.layer.convert(bounds, from: layer)
    }

    override func scenePoint(fromWindow point: NSPoint) -> NSPoint {
        sceneLocal(convert(point, from: nil))
    }

    override func windowRect(fromScene rect: NSRect) -> NSRect {
        guard rootHost != nil, hasLayerContent, let layer else { return super.windowRect(fromScene: rect) }
        return convert(layer.convert(rect, from: root.layer), to: nil)
    }

    override func toolTipRect(fromScene rect: NSRect) -> NSRect? {
        rootHost == nil ? rect : nil
    }

    private func sceneLocal(_ point: NSPoint) -> NSPoint {
        guard rootHost != nil, hasLayerContent, let layer else { return point }
        return root.layer.convert(point, from: layer)
    }

    func refreshHostedToolTips() {
        guard rootHost != nil else { return }
        removeAllToolTips()
        guard hasLayerContent, let layer else { return }
        let visible = bounds
        for node in avatars {
            guard let name = node.control.toolTip, !name.isEmpty else { continue }
            let rect = layer.convert(node.control.frame, from: root.layer).intersection(visible)
            if !rect.isEmpty {
                addToolTip(rect, owner: name as NSString, userData: nil)
            }
        }
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { containerFlipped }

    override func nodeGeometryDidChange() {
        if layoutFollowsNodes {
            super.nodeGeometryDidChange()
        }
    }

    var avatars: [ChatFloatingAvatarNode] {
        guard hasLayerContent else { return [] }
        return root.children.compactMap { registered[ObjectIdentifier($0)] }
    }

    func contains(_ node: ChatFloatingAvatarNode) -> Bool {
        return hasLayerContent && node.control.parent === root
    }

    var avatarCount: Int {
        return registered.count
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard hasLayerContent, !isHidden, let superview else { return nil }
        return hitNode(at: sceneLocal(convert(point, from: superview))) != nil ? self : nil
    }

    override func isAccessibilityElement() -> Bool {
        return false
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let window, let superview, hasLayerContent else { return super.accessibilityHitTest(point) }
        let location = window.convertPoint(fromScreen: point)
        if hitNode(at: scenePoint(fromWindow: location)) != nil {
            return super.accessibilityHitTest(point)
        }
        let local = superview.convert(location, from: nil)
        if let index = superview.subviews.firstIndex(where: { $0 === self }) {
            for sibling in superview.subviews[..<index].reversed() where !sibling.isHidden && sibling.frame.contains(local) {
                return sibling.accessibilityHitTest(point)
            }
        }
        return NSAccessibility.unignoredAncestor(of: superview)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for node in avatars {
            node.avatar.updateScale(backingScaleFactor)
            node.avatar.hostDidMoveToWindow()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for node in avatars {
            node.avatar.updateScale(backingScaleFactor)
        }
    }

    func detach(_ node: ChatFloatingAvatarNode) {
        guard contains(node) else { return }
        do { try root.setChildren(root.children.filter { $0 !== node.control }) }
        catch { assertionFailure("Invalid floating avatar tree") }
        registered[ObjectIdentifier(node.control)] = nil
        node.avatar.displayView = nil
    }

    func place(_ nodes: [ChatFloatingAvatarNode]) {
        if hasLayerContent {
            let children = root.children
            if children.count == nodes.count {
                var same = true
                for index in 0 ..< nodes.count where children[index] !== nodes[index].control {
                    same = false
                    break
                }
                if same {
                    return
                }
            }
        } else if nodes.isEmpty {
            return
        }
        let wanted = Set(nodes.map { ObjectIdentifier($0.control) })
        let others = hasLayerContent ? root.children.filter { !wanted.contains(ObjectIdentifier($0)) } : []
        let next: [ChatLayerNode] = others + nodes.map { $0.control as ChatLayerNode }
        guard hasLayerContent || !next.isEmpty else { return }
        if root.children.count == next.count && zip(root.children, next).allSatisfy({ $0 === $1 }) {
            return
        }
        let added = nodes.filter { registered[ObjectIdentifier($0.control)] == nil }
        for node in nodes {
            registered[ObjectIdentifier(node.control)] = node
        }
        do { try root.setChildren(next) }
        catch { assertionFailure("Invalid floating avatar tree") }
        for node in added {
            node.avatar.updateScale(backingScaleFactor)
            node.avatar.displayView = self
        }
    }

    func releaseWhenIdle() {
        guard hasLayerContent, registered.isEmpty else { return }
        releaseDue = CACurrentMediaTime() + 1
        guard !releaseScheduled else { return }
        releaseScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.releaseIfIdle()
        }
    }

    private func releaseIfIdle() {
        let wait = releaseDue - CACurrentMediaTime()
        if wait > 0.01 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.releaseIfIdle()
            }
            return
        }
        releaseScheduled = false
        releaseEmptyLayerContent()
    }

    func remove(_ node: ChatFloatingAvatarNode, animated: Bool) {
        guard contains(node) else { return }
        guard animated else {
            detach(node)
            releaseWhenIdle()
            recycle?(node)
            return
        }
        let layer = node.control.layer
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.animateAlpha(from: CGFloat(from), to: 0, duration: 0.2, timingFunction: .easeOut, removeOnCompletion: false, completion: { [weak self, weak node] finish in
            guard finish, let self, let node, self.contains(node) else { return }
            self.detach(node)
            self.releaseWhenIdle()
            self.recycle?(node)
        })
    }
}

final class ChatFloatingAvatarNode {
    static let size = NSMakeSize(36, 36)

    let control: ChatLayerControlNode
    let avatar = AvatarImageLayer(font: .avatar(.title))
    private(set) var shownPeer: Peer?
    private var shownFilter = theme.contentFilter

    init() {
        let container = SimpleLayer()
        container.anchorPoint = .zero
        control = ChatLayerControlNode(id: AnyHashable(UUID()), layer: container)
        avatar.anchorPoint = .zero
        avatar.updateScale(System.backingScale)
        avatar.frame = ChatFloatingAvatarNode.size.bounds
        container.addSublayer(avatar)
        control.frame = ChatFloatingAvatarNode.size.bounds
        control.scaleOnClick = true
        control.accessibilityRole = .button
    }

    var layer: CALayer { control.layer }
    var frame: NSRect { control.frame }
    var scene: ChatLayerSceneView? { control.scene }

    func setPeer(item: any ChatFloatingAvatarRow, peer: Peer, message: Message?) {
        let context = item.chatInteraction.interactionContext
        if shownPeer.map({ !$0.isEqual(peer) }) ?? true || shownFilter != theme.contentFilter {
            if let table = item.chatHistory, table.view.window == nil {
                avatar.attemptLoadNextSynchronous = true
            }
            avatar.setPeer(account: context.account, peer: peer, message: message, size: nil, disableForum: false)
            avatar.attemptLoadNextSynchronous = false
            shownPeer = peer
            shownFilter = theme.contentFilter
        }
        control.removeAllHandlers()
        control.set(handler: { [weak item] _ in
            if item?.chatInteraction.presentation.isSelecting == true {
                item?.chatInteraction.toggleUnderMouseMessage()
            } else {
                item?.openInfo()
            }
        }, for: .Click)
        control.toolTip = item.nameHide
        control.accessibilityLabel = item.nameHide.flatMap { $0.isEmpty ? nil : $0 } ?? peer.displayTitle
    }
}

final class ChatFloatingAvatar {
    static var usesNodes: Bool = true

    let view: ChatAvatarView?
    let node: ChatFloatingAvatarNode?

    init(_ item: any ChatFloatingAvatarRow, reusing reusable: ChatFloatingAvatarNode? = nil) {
        if ChatFloatingAvatar.prefersNode(item), let peer = item.peer {
            let node = reusable ?? ChatFloatingAvatarNode()
            node.setPeer(item: item, peer: peer, message: item.message)
            if peer.id.id._internalGetInt64Value() != 0 {
                node.control.contextMenu = ChatAvatarContextMenu.photoContextMenu(item, peer: peer, setOpenProgress: { _ in })
            } else {
                node.control.contextMenu = nil
            }
            self.node = node
            self.view = nil
        } else {
            self.view = ChatHistoryAvatar.makePhotoView(item)
            self.node = nil
        }
    }

    static func prefersNode(_ item: any ChatFloatingAvatarRow) -> Bool {
        guard usesNodes, let peer = item.peer else { return false }
        if item.entry.additionalData.authorStoryStats != nil {
            return false
        }
        if peer.isPremium, peer.hasVideo, !TelegramUtilsHooks.shared.isLite(.animations) {
            return false
        }
        return true
    }

    func canPresent(_ item: any ChatFloatingAvatarRow) -> Bool {
        return (node != nil) == ChatFloatingAvatar.prefersNode(item)
    }

    func setPeer(item: any ChatFloatingAvatarRow, peer: Peer) {
        if let node {
            node.setPeer(item: item, peer: peer, message: item.message)
        } else {
            view?.setPeer(item: item, peer: peer, storyStats: item.entry.additionalData.authorStoryStats, message: item.message)
        }
    }

    var storyControl: NSView? {
        return view?.storyControl
    }
}
