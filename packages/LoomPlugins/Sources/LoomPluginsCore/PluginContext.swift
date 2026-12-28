import Foundation
import LoomCore
import LoomTelegramAPI

public struct LoomPluginPeer: Equatable {
    public let id: String
    public init?(_ id: String) { guard TelegramReadPeerID(id)?.string == id else { return nil }; self.id = id }
    public init(namespace: Int32, id: Int64) { self.id = "peer:\(namespace):\(id)" }
}

public struct LoomPluginMessage: Equatable {
    public let peer: LoomPluginPeer
    public let id: String
    public init(peer: LoomPluginPeer, namespace: Int32, id: Int32) {
        self.peer = peer; self.id = "message:\(peer.id.dropFirst(5)):\(namespace):\(id)"
    }
}

extension String {
    package func truncatedUTF8(_ maxBytes: Int) -> String {
        var bytes = utf8.prefix(maxBytes)
        while !bytes.isEmpty && String(bytes: bytes, encoding: .utf8) == nil { bytes = bytes.dropLast() }
        return String(decoding: bytes, as: UTF8.self)
    }
}

public enum LoomPluginContext: Equatable {
    case messageMenu(LoomPluginMessage), message, chatMenu(LoomPluginPeer), chatHeader(LoomPluginPeer)
    case chatInputAccessory(peer: LoomPluginPeer, prefix: String)
    case sidePanel(LoomPluginPeer, message: LoomPluginMessage? = nil, payload: Value? = nil)
    case floatingPanel(LoomPluginPeer?, message: LoomPluginMessage? = nil, payload: Value? = nil)
    case settings, chatListBadge(LoomPluginPeer), link(route: String, payload: String)
    case command(name: String, arguments: String, peer: LoomPluginPeer)
    case widget(LoomPluginPeer?, size: LoomPluginWidgetSize = .medium)
    case page(LoomPluginPeer?, payload: Value? = nil), modal(LoomPluginPeer?, payload: Value? = nil)
    case tab, chatListMenu, emptyChat
    case overlay(LoomPluginOverlayTarget, peer: LoomPluginPeer? = nil, payload: Value? = nil)
    case newMessage(LoomPluginMessage), event(LoomPluginPoint, TelegramEvent, batch: [TelegramEvent] = []), timer

    public var point: LoomPluginPoint {
        switch self {
        case .messageMenu: return .messageMenu; case .message: return .message
        case .chatMenu: return .chatMenu; case .chatHeader: return .chatHeader
        case .chatInputAccessory: return .chatInputAccessory; case .sidePanel: return .sidePanel
        case .floatingPanel: return .floatingPanel; case .settings: return .settings
        case .chatListBadge: return .chatListBadge; case .link: return .link
        case .command: return .command; case .widget: return .widget
        case .page: return .page; case .modal: return .modal
        case .tab: return .tab; case .chatListMenu: return .chatListMenu
        case .emptyChat: return .emptyChat; case .overlay: return .overlay
        case .newMessage: return .newMessage; case let .event(point, _, _): return point; case .timer: return .timer
        }
    }

    public var peer: LoomPluginPeer? {
        switch self {
        case let .chatMenu(p), let .chatHeader(p), let .chatInputAccessory(p, _),
             let .sidePanel(p, _, _), let .chatListBadge(p), let .command(_, _, p): return p
        case let .floatingPanel(p, _, _), let .widget(p, _), let .page(p, _), let .modal(p, _), let .overlay(_, p, _): return p
        case let .messageMenu(m), let .newMessage(m): return m.peer
        case let .event(_, event, _): return event.peerId.flatMap { LoomPluginPeer($0.string) }
        default: return nil
        }
    }

    public var message: LoomPluginMessage? {
        switch self {
        case let .messageMenu(m), let .newMessage(m), let .sidePanel(_, m?, _), let .floatingPanel(_, m?, _): return m
        case let .event(_, event, _):
            guard let msgId = event.messageId, let peer = LoomPluginPeer(msgId.peer.string) else { return nil }
            return LoomPluginMessage(peer: peer, namespace: msgId.namespace, id: msgId.id)
        default: return nil
        }
    }

    public func value(_ allows: (String) -> Bool) -> Value {
        var fields: [String: Value] = ["point": .string(point.rawValue)]
        if let peer, allows("chats.read") || allows("messages.read") { fields["peerId"] = .string(peer.id) }
        switch self {
        case let .messageMenu(message):
            if allows("messages.read") { fields["messageId"] = .string(message.id) }
        case let .newMessage(message):
            if allows("messages.read") {
                fields["messageId"] = .string(message.id); fields["messageIds"] = .list([.string(message.id)]); fields["batchCount"] = .int(1)
            }
        case let .sidePanel(_, message, payload), let .floatingPanel(_, message, payload):
            if let message, allows("messages.read") { fields["messageId"] = .string(message.id) }
            if let payload { fields["payload"] = payload }
        case let .chatInputAccessory(_, prefix): fields["inputPrefix"] = .string(prefix.truncatedUTF8(256))
        case let .page(_, payload), let .modal(_, payload): if let payload { fields["payload"] = payload }
        case let .widget(_, size): fields["widgetSize"] = .string(size.rawValue)
        case let .overlay(target, _, payload):
            fields["target"] = .string(target.description)
            if case let .screen(id) = target { fields["screen"] = .string(id) }
            if let payload, allows("messages.read") { fields["payload"] = payload }
        case let .event(point, event, batch):
            if let messageId = event.messageId, allows("messages.read") { fields["messageId"] = .string(messageId.string) }
            if let required = point.requiredEventPermission, allows(required) {
                fields["event"] = event.payload
                if point == .newMessage {
                    let allEvents = batch.isEmpty ? [event] : Array(batch.prefix(16))
                    fields["messageIds"] = .list(allEvents.compactMap { $0.messageId?.string }.map(Value.string))
                    fields["events"] = .list(allEvents.map(\.payload))
                    fields["batchCount"] = .int(allEvents.count)
                }
            }
        case let .link(route, payload):
            fields["route"] = .string(route); fields["payload"] = .string(String(payload.prefix(1024)))
        case let .command(name, arguments, _):
            fields["name"] = .string(name); fields["arguments"] = .string(String(arguments.prefix(1024)))
        default: break
        }
        return .record(LoomRecord(fields))
    }
}

public struct LoomPluginContribution: Hashable {
    public let pluginID: String
    public let entryID: String
    public let point: LoomPluginPoint
    public let title: String
    public let widgetSize: LoomPluginWidgetSize?
    public let symbolName: String?
    public let ownsHeader: Bool
    public let window: LoomPluginManifest.Entry.WindowConfiguration?

    package init(pluginID: String, entry: LoomPluginManifest.Entry) {
        self.pluginID = pluginID; entryID = entry.id; point = entry.point
        title = entry.title; widgetSize = entry.size; symbolName = entry.tabSymbolName; ownsHeader = entry.drawsOwnHeader
        window = entry.window
    }
}

extension LoomPluginContext {
    package static func fixture(for entry: LoomPluginManifest.Entry, message: LoomPluginMessage,
                                inputPrefix: String = "", panelMessage: Bool = false,
                                linkPayload: String, commandArguments: String,
                                event: (TelegramEventKind) -> TelegramEvent? = { _ in nil }) -> Self {
        let peer = message.peer
        if let kind = entry.point.eventKind, let sample = event(kind) { return .event(entry.point, sample) }
        switch entry.point {
        case .messageMenu: return .messageMenu(message); case .message: return .message
        case .chatMenu: return .chatMenu(peer); case .chatHeader: return .chatHeader(peer)
        case .chatInputAccessory: return .chatInputAccessory(peer: peer, prefix: inputPrefix)
        case .sidePanel: return .sidePanel(peer, message: panelMessage ? message : nil)
        case .floatingPanel: return .floatingPanel(peer, message: panelMessage ? message : nil)
        case .settings: return .settings; case .tab: return .tab
        case .chatListMenu: return .chatListMenu; case .emptyChat: return .emptyChat
        case .chatListBadge: return .chatListBadge(peer)
        case .link: return .link(route: entry.trigger ?? "", payload: linkPayload)
        case .command: return .command(name: entry.trigger ?? "", arguments: commandArguments, peer: peer)
        case .widget: return .widget(peer, size: entry.size ?? .medium)
        case .page: return .page(peer); case .modal: return .modal(peer)
        case .overlay: return .overlay(entry.overlayTarget ?? .window, peer: peer)
        case .newMessage: return .newMessage(message); case .timer: return .timer
        default: return .event(entry.point, TelegramEvent(kind: entry.point.eventKind ?? .newMessage, timestamp: 1_795_000_000, payload: .record([:])))
        }
    }
}
