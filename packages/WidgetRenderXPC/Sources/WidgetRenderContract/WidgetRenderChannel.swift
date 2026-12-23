import Foundation
import PlatformServices

public protocol WidgetRenderServiceXPC: AnyObject {
    func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void)
    func prewarm(width: Double, scale: Double)
    func load()
    func send(_ json: String)
    func setTheme(_ theme: String)
    func setVisible(_ visible: Bool)
    func setSize(width: Double, height: Double, scale: Double)
    func setViewport(top: Double, height: Double)
    func update(settings: Data)
    func input(_ event: Data)
    func ask(_ request: Data, reply: @escaping (Data) -> Void)
    func shown(frame: Int)
    func destroy()
}

public protocol WidgetRenderClientXPC: AnyObject {
    associatedtype Surface: AnyObject
    func preparedMessage(_ payload: Data, sourceBytes: Int)
    func diag(_ kind: String, detail: String)
    func reset()
    func surface(_ slot: Int, surface: Surface)
    func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int)
    func state(_ data: Data)
    func surfaces(_ data: Data)
    func menu(_ data: Data, reply: @escaping (Int) -> Void)
}

public final class WidgetRenderServiceChannel: WidgetRenderServiceXPC {
    fileprivate enum Kind: UInt16 {
        case open = 1, prewarm, load, send, setTheme, setVisible, setSize, setViewport, update, input, ask, shown, destroy
    }

    private let channel: IsolatedChannel

    public init(_ channel: IsolatedChannel) { self.channel = channel }

    private func post(_ kind: Kind, capacity: Int = 0, _ write: (inout IsolatedWriter) -> Void = { _ in }) {
        channel.send(kind.rawValue, WidgetRenderChannel.body(capacity: capacity, write))
    }

    public func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) {
        let body = WidgetRenderChannel.body { $0.put(theme); $0.put(width); $0.put(scale); $0.put(settings) }
        channel.call(Kind.open.rawValue, body) { answer in
            guard let answer else { return }
            reply(IsolatedReader.read(answer) { try $0.optional { try $0.string(maximum: 4096) } } ?? "the widget render service sent an unreadable answer")
        }
    }

    public func prewarm(width: Double, scale: Double) { post(.prewarm) { $0.put(width); $0.put(scale) } }
    public func load() { post(.load) }
    public func send(_ json: String) { post(.send, capacity: 4 + json.utf8.count) { $0.put(json) } }
    public func setTheme(_ theme: String) { post(.setTheme) { $0.put(theme) } }
    public func setVisible(_ visible: Bool) { post(.setVisible) { $0.put(visible) } }
    public func setSize(width: Double, height: Double, scale: Double) { post(.setSize) { $0.put(width); $0.put(height); $0.put(scale) } }
    public func setViewport(top: Double, height: Double) { post(.setViewport) { $0.put(top); $0.put(height) } }
    public func update(settings: Data) { post(.update) { $0.put(settings) } }
    public func input(_ event: Data) { post(.input) { $0.put(event) } }
    public func ask(_ request: Data, reply: @escaping (Data) -> Void) { channel.call(Kind.ask.rawValue, request) { reply($0 ?? Data()) } }
    public func shown(frame: Int) { post(.shown) { $0.put(Int64(frame)) } }
    public func destroy() { post(.destroy) }
}

public final class WidgetRenderClientChannel<Surface: AnyObject>: WidgetRenderClientXPC {
    fileprivate enum Kind: UInt16 {
        case preparedMessage = 1, diag, reset, surface, frame, state, surfaces, menu
    }

    private weak var channel: IsolatedChannel?

    public init(_ channel: IsolatedChannel) { self.channel = channel }

    private func post(_ kind: Kind, capacity: Int = 0, attachments: IsolatedAttachments = IsolatedAttachments(), _ write: (inout IsolatedWriter) -> Void = { _ in }) {
        channel?.send(kind.rawValue, WidgetRenderChannel.body(capacity: capacity, write), attachments: attachments)
    }

    public func preparedMessage(_ payload: Data, sourceBytes: Int) {
        post(.preparedMessage, capacity: 12 + payload.count) { $0.put(Int64(sourceBytes)); $0.put(payload) }
    }

    public func diag(_ kind: String, detail: String) { post(.diag) { $0.put(kind); $0.put(detail) } }
    public func reset() { post(.reset) }
    public func surface(_ slot: Int, surface: Surface) { post(.surface, attachments: IsolatedAttachments(surfaces: [surface])) { $0.put(Int32(slot)) } }

    public func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) {
        post(.frame) { $0.put(Int64(number)); $0.put(Int32(slot)); $0.put(width); $0.put(height); $0.put(top); $0.put(Int64(sizes)) }
    }

    public func state(_ data: Data) { post(.state) { $0.put(data) } }
    public func surfaces(_ data: Data) { post(.surfaces) { $0.put(data) } }

    public func menu(_ data: Data, reply: @escaping (Int) -> Void) {
        guard let channel else { return reply(-1) }
        channel.call(Kind.menu.rawValue, data) { answer in
            reply(answer.flatMap { IsolatedReader.read($0) { Int(try $0.integer(Int32.self)) } } ?? -1)
        }
    }
}

public enum WidgetRenderChannel {
    public static func receive(_ message: IsolatedChannel.Message, for service: WidgetRenderServiceXPC) -> Bool {
        guard message.attachments.isEmpty, let kind = WidgetRenderServiceChannel.Kind(rawValue: message.kind) else { return false }
        if let reply = message.reply {
            switch kind {
            case .open:
                guard let options = IsolatedReader.read(message.body, { reader in
                    (theme: try reader.text(), width: try reader.number(), scale: try reader.number(), settings: try reader.payload())
                }) else { return false }
                service.open(theme: options.theme, width: options.width, scale: options.scale, settings: options.settings) { error in
                    reply(body { $0.put(error) { $0.put($1) } })
                }
            case .ask: service.ask(message.body, reply: reply)
            default: return false
            }
            return true
        }
        return perform(message.body) { reader in
            switch kind {
            case .prewarm:
                let (width, scale) = (try reader.number(), try reader.number())
                return { service.prewarm(width: width, scale: scale) }
            case .load: return service.load
            case .send:
                let json = try reader.text()
                return { service.send(json) }
            case .setTheme:
                let theme = try reader.text()
                return { service.setTheme(theme) }
            case .setVisible:
                let visible = try reader.bool()
                return { service.setVisible(visible) }
            case .setSize:
                let (width, height, scale) = (try reader.number(), try reader.number(), try reader.number())
                return { service.setSize(width: width, height: height, scale: scale) }
            case .setViewport:
                let (top, height) = (try reader.number(), try reader.number())
                return { service.setViewport(top: top, height: height) }
            case .update:
                let settings = try reader.payload()
                return { service.update(settings: settings) }
            case .input:
                let event = try reader.payload()
                return { service.input(event) }
            case .shown:
                let frame = Int(try reader.integer(Int64.self))
                return { service.shown(frame: frame) }
            case .destroy: return service.destroy
            case .open, .ask: throw IsolatedFailureCode.malformedInput
            }
        }
    }

    public static func receive<Client: WidgetRenderClientXPC>(_ message: IsolatedChannel.Message, for client: Client) -> Bool {
        guard let kind = WidgetRenderClientChannel<Client.Surface>.Kind(rawValue: message.kind), message.attachments.files.isEmpty, message.attachments.surfaces.count == (kind == .surface ? 1 : 0) else { return false }
        if let reply = message.reply {
            guard kind == .menu else { return false }
            client.menu(message.body) { choice in reply(body { $0.put(Int32(truncatingIfNeeded: choice)) }) }
            return true
        }
        return perform(message.body) { reader in
            switch kind {
            case .preparedMessage:
                let (sourceBytes, payload) = (Int(try reader.integer(Int64.self)), try reader.payload())
                return { client.preparedMessage(payload, sourceBytes: sourceBytes) }
            case .diag:
                let (kind, detail) = (try reader.text(), try reader.text())
                return { client.diag(kind, detail: detail) }
            case .reset: return client.reset
            case .surface:
                let slot = Int(try reader.integer(Int32.self))
                guard let surface = message.attachments.surfaces[0] as? Client.Surface else { throw IsolatedFailureCode.malformedInput }
                return { client.surface(slot, surface: surface) }
            case .frame:
                let (number, slot) = (Int(try reader.integer(Int64.self)), Int(try reader.integer(Int32.self)))
                let (width, height, top) = (try reader.number(), try reader.number(), try reader.number())
                let sizes = Int(try reader.integer(Int64.self))
                return { client.frame(number, slot: slot, width: width, height: height, top: top, sizes: sizes) }
            case .state:
                let state = try reader.payload()
                return { client.state(state) }
            case .surfaces:
                let surfaces = try reader.payload()
                return { client.surfaces(surfaces) }
            case .menu: throw IsolatedFailureCode.malformedInput
            }
        }
    }

    fileprivate static func body(capacity: Int = 0, _ write: (inout IsolatedWriter) -> Void) -> Data {
        var writer = IsolatedWriter(capacity: capacity)
        write(&writer)
        return writer.data
    }

    private static func perform(_ body: Data, _ read: (inout IsolatedReader) throws -> () -> Void) -> Bool {
        guard let action = IsolatedReader.read(body, read) else { return false }
        action()
        return true
    }
}

private extension IsolatedReader {
    mutating func text() throws -> String { try string(maximum: WidgetServiceHelper.maximumMessageBytes) }
    mutating func payload() throws -> Data { try bytes(maximum: WidgetServiceHelper.maximumMessageBytes) }
    mutating func number() throws -> Double { Double(bitPattern: try integer()) }
}
