import Foundation
import LoomUI
import PlatformServices
import TelegramContext
import TelegramUtils
import Postbox
import LocalAgent
import InputDataUI
import LoomCore

public struct AIFloatingMessageTarget {
    public let message: Message
    public let chat: Peer?
    public let rect: NSRect
    public let view: PlatformHost
    public let overlay: PlatformHost?
    public let cornerRadius: CGFloat
    public let bubble: Value?
    public let quote: AIAssistantRecord.Quote

    public init(message: Message, chat: Peer? = nil, rect: NSRect, view: PlatformHost, overlay: PlatformHost? = nil, cornerRadius: CGFloat, bubble: Value? = nil, quote: AIAssistantRecord.Quote) {
        self.message = message
        self.chat = chat
        self.rect = rect
        self.view = view
        self.overlay = overlay
        self.cornerRadius = cornerRadius
        self.bubble = bubble
        self.quote = quote
    }

    public static func quote(_ message: Message, chat: Peer) -> AIAssistantRecord.Quote {
        var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.media.isEmpty {
            text = text.isEmpty ? "[media]" : "\(text) [with media]"
        }
        let author = message.author?.displayTitle ?? chat.displayTitle
        return AIAssistantRecord.Quote(peer: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id, chat: chat.displayTitle, author: author, text: text)
    }
}

struct AIFloatingPeerTarget {
    let peer: Peer
    let rect: NSRect
    let view: PlatformHost
    let cornerRadius: CGFloat

    init(peer: Peer, rect: NSRect, view: PlatformHost, cornerRadius: CGFloat) {
        self.peer = peer
        self.rect = rect
        self.view = view
        self.cornerRadius = cornerRadius
    }
}

final class AIFloatingMessageHighlight {
    private static let glowInset: CGFloat = 18
    private static let raisedZ: CGFloat = 1000

    private let screen: LoomEmbeddedScreen

    convenience init?(target: AIFloatingMessageTarget, context: any AccountContextProtocol) {
        self.init(rect: target.rect, view: target.overlay ?? target.view, cornerRadius: target.cornerRadius, bubble: target.bubble, context: context)
    }

    convenience init?(target: AIFloatingPeerTarget, context: any AccountContextProtocol) {
        self.init(rect: target.rect, view: target.view.hostWindow?.contentHost ?? target.view, cornerRadius: target.cornerRadius, context: context)
    }

    convenience init?(target: AIFloatingWindowTarget, context: any AccountContextProtocol) {
        self.init(rect: target.rect, view: target.view.hostWindow?.contentHost ?? target.view, cornerRadius: target.cornerRadius, context: context)
    }

    init?(rect: NSRect, view: PlatformHost, cornerRadius: CGFloat, bubble: Value? = nil, bottom: Bool = false, context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return nil
        }
        let local = view.rect(rect, fromHost: nil)
        let inset = AIFloatingMessageHighlight.glowInset
        let state: [String: Value] = [
            "width": .double(Double(local.width)),
            "height": .double(Double(local.height)),
            "radius": .double(Double(cornerRadius)),
            "bubble": bubble ?? .null,
        ]
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "ai.floating.highlight", bundle: .module),
            environment: environment,
            account: context as AnyObject,
            frame: local.insetBy(dx: -inset, dy: -inset),
            state: state,
            prefetchImages: false
        ) else {
            return nil
        }
        self.screen = screen
        screen.view.passesThroughNonInteractive = true
        screen.view.setAccessibilityElement(false)
        screen.view.setAccessibilityHidden(true)
        let host = (view as? LoomHost)?.appKitView
        if bottom {
            host?.addSubview(screen.view, positioned: .below, relativeTo: nil)
        } else {
            host?.addSubview(screen.view)
            screen.view.layer?.zPosition = AIFloatingMessageHighlight.raisedZ
        }
    }

    func arm() {
        screen.handle("arm")
    }

    func hide() {
        let screen = self.screen
        screen.handle("hide")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            screen.view.removeFromSuperview()
        }
    }
}
