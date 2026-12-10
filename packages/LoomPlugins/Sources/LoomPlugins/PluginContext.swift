import Foundation
import LoomCore
import LoomTelegramAPI

public struct LoomPluginPeer: Equatable {
    public let id: String

    public init?(_ id: String) {
        guard TelegramReadPeerID(id)?.string == id else { return nil }
        self.id = id
    }

    public init(namespace: Int32, id: Int64) {
        self.id = "peer:\(namespace):\(id)"
    }
}

public struct LoomPluginMessage: Equatable {
    public let peer: LoomPluginPeer
    public let id: String

    public init(peer: LoomPluginPeer, namespace: Int32, id: Int32) {
        self.peer = peer
        self.id = "message:\(peer.id.dropFirst(5)):\(namespace):\(id)"
    }
}

public enum LoomPluginContext: Equatable {
    case messageMenu(LoomPluginMessage)
    case message
    case chatMenu(LoomPluginPeer)
    case chatHeader(LoomPluginPeer)
    case chatInputAccessory(peer: LoomPluginPeer, prefix: String)
    case sidePanel(LoomPluginPeer, message: LoomPluginMessage? = nil, payload: Value? = nil)
    case floatingPanel(LoomPluginPeer?, message: LoomPluginMessage? = nil, payload: Value? = nil)
    case settings
    case chatListBadge(LoomPluginPeer)
    case link(route: String, payload: String)
    case command(name: String, arguments: String, peer: LoomPluginPeer)
    case widget(LoomPluginPeer?, size: LoomPluginWidgetSize = .medium)
    case page(LoomPluginPeer?, payload: Value? = nil)
    case modal(LoomPluginPeer?, payload: Value? = nil)
    case tab
    case chatListMenu
    case emptyChat
    case overlay(LoomPluginOverlayTarget, peer: LoomPluginPeer? = nil, payload: Value? = nil)
    case newMessage(LoomPluginMessage)
    case event(LoomPluginPoint, TelegramEvent, batch: [TelegramEvent] = [])
    case timer

    public var point: LoomPluginPoint {
        switch self {
        case .messageMenu: return .messageMenu
        case .message: return .message
        case .chatMenu: return .chatMenu
        case .chatHeader: return .chatHeader
        case .chatInputAccessory: return .chatInputAccessory
        case .sidePanel: return .sidePanel
        case .floatingPanel: return .floatingPanel
        case .settings: return .settings
        case .chatListBadge: return .chatListBadge
        case .link: return .link
        case .command: return .command
        case .widget: return .widget
        case .page: return .page
        case .modal: return .modal
        case .tab: return .tab
        case .chatListMenu: return .chatListMenu
        case .emptyChat: return .emptyChat
        case .overlay: return .overlay
        case .newMessage: return .newMessage
        case let .event(point, _, _): return point
        case .timer: return .timer
        }
    }

    public var peer: LoomPluginPeer? {
        switch self {
        case let .chatMenu(peer), let .chatHeader(peer), let .chatInputAccessory(peer, _),
             let .sidePanel(peer, _, _), let .chatListBadge(peer), let .command(_, _, peer):
            return peer
        case let .floatingPanel(peer, _, _), let .widget(peer, _), let .page(peer, _), let .modal(peer, _), let .overlay(_, peer, _): return peer
        case let .messageMenu(message), let .newMessage(message): return message.peer
        case let .event(_, event, _): return event.peerId.flatMap { LoomPluginPeer($0.string) }
        default: return nil
        }
    }

    public var message: LoomPluginMessage? {
        switch self {
        case let .messageMenu(message), let .newMessage(message):
            return message
        case let .sidePanel(_, message, _), let .floatingPanel(_, message, _):
            return message
        case let .event(_, event, _):
            guard let msgId = event.messageId, let peer = LoomPluginPeer(msgId.peer.string) else { return nil }
            return LoomPluginMessage(peer: peer, namespace: msgId.namespace, id: msgId.id)
        default:
            return nil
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
                fields["messageId"] = .string(message.id)
                fields["messageIds"] = .list([.string(message.id)])
                fields["batchCount"] = .int(1)
            }
        case let .sidePanel(_, message, payload), let .floatingPanel(_, message, payload):
            if let message, allows("messages.read") { fields["messageId"] = .string(message.id) }
            if let payload { fields["payload"] = payload }
        case let .chatInputAccessory(_, prefix):
            var bytes = prefix.utf8.prefix(256)
            while !bytes.isEmpty && String(bytes: bytes, encoding: .utf8) == nil { bytes = bytes.dropLast() }
            fields["inputPrefix"] = .string(String(decoding: bytes, as: UTF8.self))
        case let .page(_, payload), let .modal(_, payload):
            if let payload { fields["payload"] = payload }
        case let .widget(_, size):
            fields["widgetSize"] = .string(size.rawValue)
        case let .overlay(target, _, payload):
            fields["target"] = .string(target.description)
            if case let .screen(id) = target { fields["screen"] = .string(id) }
            if let payload, allows("messages.read") { fields["payload"] = payload }
        case let .event(point, event, batch):
            if let messageId = event.messageId, allows("messages.read") {
                fields["messageId"] = .string(messageId.string)
            }
            if let required = point.requiredEventPermission, allows(required) {
                fields["event"] = event.payload
                if point == .newMessage {
                    let allEvents = batch.isEmpty ? [event] : Array(batch.prefix(16))
                    let ids = allEvents.compactMap { $0.messageId?.string }
                    fields["messageIds"] = .list(ids.map(Value.string))
                    fields["events"] = .list(allEvents.map(\.payload))
                    fields["batchCount"] = .int(allEvents.count)
                }
            }
        case let .link(route, payload):
            fields["route"] = .string(route)
            fields["payload"] = .string(String(payload.prefix(1024)))
        case let .command(name, arguments, _):
            fields["name"] = .string(name)
            fields["arguments"] = .string(String(arguments.prefix(1024)))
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

    init(pluginID: String, entry: LoomPluginManifest.Entry) {
        self.pluginID = pluginID
        entryID = entry.id
        point = entry.point
        title = entry.title
        widgetSize = entry.size
        symbolName = entry.tabSymbolName
    }
}
