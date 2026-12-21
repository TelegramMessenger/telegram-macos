import InputDataUI
import Cocoa
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramUtils
import TelegramTheme
import LoomCore
import LoomUI

final class ChatFloatingAvatarNode: LoomHostedLayer {
    static var size: NSSize {
        let side = ChatHistoryMetrics.current.avatarSize
        return NSMakeSize(side, side)
    }

    let layer: CALayer = SimpleLayer()
    let source = "floating-avatar:" + UUID().uuidString
    weak var surface: ChatFloatingAvatarSurface?
    weak var item: (any ChatFloatingAvatarRow)?
    var toolTip: String?
    var accessibilityLabel: String?
    var contextMenu: (() -> LoomMenuHost?)?
    let avatar = ChatPeerAvatarLayer(size: ChatFloatingAvatarNode.size)
    private(set) var shownPeer: Peer?
    private var shownFilter = theme.contentFilter

    init() {
        layer.anchorPoint = .zero
        layer.edgeAntialiasingMask = []
        layer.bounds = ChatFloatingAvatarNode.size.bounds
        avatar.layer.anchorPoint = .zero
        avatar.updateScale(System.backingScale)
        avatar.layer.frame = ChatFloatingAvatarNode.size.bounds
        layer.addSublayer(avatar.layer)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        avatar.updateScale(scale)
        if layer.bounds.size != size {
            layer.bounds = size.bounds
            avatar.layer.frame = size.bounds
            avatar.setSize(size)
        }
    }

    func setPeer(item: any ChatFloatingAvatarRow, peer: Peer) {
        let context = item.chatInteraction.interactionContext
        if shownPeer.map({ !$0.isEqual(peer) }) ?? true || shownFilter != theme.contentFilter {
            let sync = item.chatHistory?.view.window == nil
            avatar.setPeer(account: context.account, peer: peer, message: item.message, synchronous: sync)
            shownPeer = peer
            shownFilter = theme.contentFilter
        }
        self.item = item
        toolTip = item.nameHide
        accessibilityLabel = toolTip.flatMap { $0.isEmpty ? nil : $0 } ?? peer.displayTitle
        contextMenu = peer.id.id._internalGetInt64Value() == 0 ? nil :
            ChatAvatarContextMenu.photoContextMenu(item, peer: peer, setOpenProgress: { _ in })
    }
}

final class ChatFloatingAvatar {
    private enum Presentation {
        case none
        case node(Peer)
        case loom(Peer, Document, video: Bool)
    }

    private enum Route: String {
        case none
        case node
        case story
        case video
    }

    private struct Facts: Hashable {
        let hasPeer: Bool
        let stories: Bool
        let premium: Bool
        let video: Bool
        let animationsLite: Bool

        var value: Value {
            .record([
                "hasPeer": .bool(hasPeer), "stories": .bool(stories), "premium": .bool(premium),
                "video": .bool(video), "animationsLite": .bool(animationsLite)
            ])
        }
    }

    private static let runtime = ChatLoomAvatar.document.map { LoomRuntime(document: $0, trust: .app) }
    private static var routes: [Facts: Route] = [:]

    private let loom: ChatLoomAvatar?
    let node: ChatFloatingAvatarNode?

    var view: NSView? {
        loom?.view
    }

    init(_ item: any ChatFloatingAvatarRow, reusing reusable: ChatFloatingAvatarNode? = nil) {
        switch Self.presentation(for: item) {
        case .none:
            node = nil
            loom = nil
        case let .node(peer):
            let node = reusable ?? ChatFloatingAvatarNode()
            node.setPeer(item: item, peer: peer)
            self.node = node
            loom = nil
        case let .loom(peer, document, video):
            loom = ChatHistoryAvatar.makeLoomAvatar(item, peer: peer, videoEnabled: video, document: document)
            node = nil
        }
    }

    private static func route(for facts: Facts) -> Route? {
        if let route = routes[facts] { return route }
        guard let runtime, runtime.handle("planFloatingAvatar", [facts.value]),
              let name = runtime.value(of: "floatingAvatarPresentation")?.asString, let route = Route(rawValue: name) else { return nil }
        routes[facts] = route
        return route
    }

    private static func presentation(for item: any ChatFloatingAvatarRow) -> Presentation {
        let peer = item.peer
        let facts = Facts(hasPeer: peer != nil, stories: item.entry.additionalData.authorStoryStats != nil,
                          premium: peer?.isPremium == true, video: peer?.hasVideo == true,
                          animationsLite: TelegramUtilsHooks.shared.isLite(.animations))
        let route = route(for: facts)
        guard let peer else { return .none }
        let resolved = route ?? .node
        switch resolved {
        case .none: return .none
        case .node: return .node(peer)
        case .story, .video:
            return ChatLoomAvatar.document.map { .loom(peer, $0, video: resolved == .video) } ?? .node(peer)
        }
    }

    static func prefersNode(_ item: any ChatFloatingAvatarRow) -> Bool {
        if case .node = presentation(for: item) { return true }
        return false
    }

    func canPresent(_ item: any ChatFloatingAvatarRow) -> Bool {
        switch Self.presentation(for: item) {
        case .none: return node == nil && view == nil
        case .node: return node != nil
        case .loom: return loom != nil
        }
    }

    func setPeer(item: any ChatFloatingAvatarRow, peer: Peer) {
        if let node {
            node.setPeer(item: item, peer: peer)
            return
        }
        if let loom, case let .loom(_, _, video) = Self.presentation(for: item) {
            loom.update(item, peer: peer, videoEnabled: video)
            return
        }
    }

    var storyControl: NSView? {
        loom?.storyControl
    }
}
