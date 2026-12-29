import Foundation
import LoomUI
import PlatformServices
import TelegramContext
import TelegramUtils
import TelegramCore
import LocalAgent
import InputDataUI
import LoomCore
import LoomTelegram

public struct AIFloatingMessageTarget {
    public let message: EngineRawMessage
    public let chat: EngineRawPeer?
    public let rect: NSRect
    public let view: PlatformHost
    public let overlay: PlatformHost?
    public let cornerRadius: CGFloat
    public let bubble: Value?
    public let quote: AIAssistantRecord.Quote

    public init(message: EngineRawMessage, chat: EngineRawPeer? = nil, rect: NSRect, view: PlatformHost, overlay: PlatformHost? = nil, cornerRadius: CGFloat, bubble: Value? = nil, quote: AIAssistantRecord.Quote) {
        self.message = message
        self.chat = chat
        self.rect = rect
        self.view = view
        self.overlay = overlay
        self.cornerRadius = cornerRadius
        self.bubble = bubble
        self.quote = quote
    }

    public static func quote(_ message: EngineRawMessage, chat: EngineRawPeer) -> AIAssistantRecord.Quote {
        var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.media.isEmpty {
            text = text.isEmpty ? "[media]" : "\(text) [with media]"
        }
        let author = message.author?.displayTitle ?? chat.displayTitle
        return AIAssistantRecord.Quote(peer: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id, chat: chat.displayTitle, author: author, text: text)
    }
}

struct AIFloatingPeerTarget {
    let peer: EngineRawPeer
    let rect: NSRect
    let view: PlatformHost
    let cornerRadius: CGFloat
}

final class AIFloatingMessageHighlight {
    struct Place {
        let rect: NSRect
        let view: PlatformHost
        let cornerRadius: CGFloat
        var bubble: Value?
        var bottom = false
    }

    private struct Facts: LoomEncodableRecord, Equatable {
        let width, height, radius: Double
    }

    private static let glowInset: CGFloat = 18
    private static let raisedZ: CGFloat = 1000

    private let screen: LoomEmbeddedScreen
    private var shown: (facts: Facts, bubble: Value)
    var view: LoomView { screen.view }

    convenience init?(_ place: Place, context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(place, environment: environment, account: context as AnyObject)
    }

    init?(_ place: Place, environment: LoomUIEnvironment, account: AnyObject?) {
        let facts = Self.facts(place), bubble = place.bubble ?? .null
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "ai.floating.highlight", bundle: .module),
            environment: environment,
            account: account,
            frame: Self.frame(place),
            state: ["width": .double(facts.width), "height": .double(facts.height), "radius": .double(facts.radius), "bubble": bubble],
            prefetchImages: false
        ) else {
            return nil
        }
        self.screen = screen
        shown = (facts, bubble)
        screen.view.passesThroughNonInteractive = true
        screen.view.setAccessibilityElement(false)
        screen.view.setAccessibilityHidden(true)
        if place.bottom {
            place.view.attachSlot(screen.view, below: (place.view as? LoomHost)?.childHosts.first as? PlatformHost)
        } else {
            place.view.attachSlot(screen.view, below: nil)
            screen.view.layer?.zPosition = AIFloatingMessageHighlight.raisedZ
        }
    }

    private static func frame(_ place: Place) -> NSRect {
        return place.view.rect(place.rect, fromHost: nil).insetBy(dx: -glowInset, dy: -glowInset)
    }

    private static func facts(_ place: Place) -> Facts {
        let size = place.view.rect(place.rect, fromHost: nil).size
        return Facts(width: Double(size.width), height: Double(size.height), radius: Double(place.cornerRadius))
    }

    func follow(_ place: Place) {
        guard place.view === screen.view.superview else { return }
        let frame = Self.frame(place), facts = Self.facts(place), bubble = place.bubble ?? .null
        if screen.view.frame != frame { screen.view.frame = frame }
        guard facts != shown.facts || bubble != shown.bubble else { return }
        shown = (facts, bubble)
        screen.handle("follow", [facts.loomValue, bubble])
    }

    func arm() {
        screen.handle("arm")
    }

    func hide() {
        let screen = self.screen
        screen.onEvent = { name, _ in
            guard name == "hidden" else { return }
            screen.onEvent = nil
            screen.view.removeFromSuperview()
        }
        if !screen.handle("hide") { screen.view.removeFromSuperview() }
    }
}

extension AIFloatingMessageHighlight.Place {
    init(_ target: AIFloatingMessageTarget) {
        self.init(rect: target.rect, view: target.overlay ?? target.view, cornerRadius: target.cornerRadius, bubble: target.bubble)
    }

    init(_ target: AIFloatingPeerTarget) {
        self.init(rect: target.rect, view: target.view.hostWindow?.contentHost ?? target.view, cornerRadius: target.cornerRadius)
    }

    init(_ target: AIFloatingWindowTarget) {
        self.init(rect: target.rect, view: target.view.hostWindow?.contentHost ?? target.view, cornerRadius: target.cornerRadius)
    }
}
