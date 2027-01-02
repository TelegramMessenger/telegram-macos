import Foundation
import PlatformServices
import TelegramRust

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
    func preparedMessage(_ payload: Data, sourceBytes: Int)
    func diag(_ kind: String, detail: String)
    func reset()
    func surface(_ slot: Int, surface: PlatformFrameSurface)
    func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int)
    func state(_ data: Data)
    func surfaces(_ data: Data)
    func menu(_ data: Data, reply: @escaping (Int) -> Void)
}

public final class WidgetRenderServiceChannel: WidgetRenderServiceXPC {
    fileprivate enum Kind: UInt16 {
        case open = 1, prewarm, load, send, setTheme, setVisible, setSize, setViewport, update, input, ask, shown, destroy
        var replyBytes: Int {
            switch self {
            case .open, .setSize: return 24
            case .prewarm, .setViewport: return 16
            case .shown: return 8
            case .send, .setTheme, .update, .input: return 4
            case .setVisible: return 1
            case .load, .ask, .destroy: return 0
            }
        }
    }

    private let channel: IsolatedChannel
    public init(_ channel: IsolatedChannel) { self.channel = channel }

    private func post(_ kind: Kind, capacity: Int = 0, _ write: (inout IsolatedWriter) -> Void = { _ in }) {
        channel.send(kind.rawValue, IsolatedWriter.write(capacity: capacity, write))
    }

    public func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) {
        let body = IsolatedWriter.write { $0.put(theme); $0.put(width); $0.put(scale); $0.put(settings) }
        channel.call(Kind.open.rawValue, body) { answer in
            guard let answer else { return }
            let unreadable = "the widget render service sent an unreadable answer"
            guard let out = WidgetRustRule.call(.decodeOpenReply, WidgetRustRule.words([UInt64(answer.count)]) + answer.prefix(5), 5) else { return reply(unreadable) }
            var r = TelegramRustReader(out)
            guard let hasError = r.u8(), hasError <= 1, let len = r.count(), r.offset == out.count else { return reply(unreadable) }
            if hasError == 0 { return reply(nil) }
            guard let text = WidgetRustRule.text(answer, 5, len) else { return reply(unreadable) }
            reply(text)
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

public final class WidgetRenderClientChannel: WidgetRenderClientXPC {
    fileprivate enum Kind: UInt16 {
        case preparedMessage = 1, diag, reset, surface, frame, state, surfaces, menu
        var replyBytes: Int {
            switch self {
            case .frame: return 44
            case .preparedMessage: return 12
            case .diag: return 8
            case .surface, .state, .surfaces: return 4
            case .reset, .menu: return 0
            }
        }
    }

    private weak var channel: IsolatedChannel?
    public init(_ channel: IsolatedChannel) { self.channel = channel }

    private func post(_ kind: Kind, capacity: Int = 0, attachments: IsolatedAttachments = IsolatedAttachments(), _ write: (inout IsolatedWriter) -> Void = { _ in }) {
        channel?.send(kind.rawValue, IsolatedWriter.write(capacity: capacity, write), attachments: attachments)
    }

    public func preparedMessage(_ payload: Data, sourceBytes: Int) { post(.preparedMessage, capacity: 12 + payload.count) { $0.put(Int64(sourceBytes)); $0.put(payload) } }
    public func diag(_ kind: String, detail: String) { post(.diag) { $0.put(kind); $0.put(detail) } }
    public func reset() { post(.reset) }
    public func surface(_ slot: Int, surface: PlatformFrameSurface) { post(.surface, attachments: IsolatedAttachments(surfaces: [surface])) { $0.put(Int32(slot)) } }
    public func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) { post(.frame) { $0.put(Int64(number)); $0.put(Int32(slot)); $0.put(width); $0.put(height); $0.put(top); $0.put(Int64(sizes)) } }
    public func state(_ data: Data) { post(.state) { $0.put(data) } }
    public func surfaces(_ data: Data) { post(.surfaces) { $0.put(data) } }

    public func menu(_ data: Data, reply: @escaping (Int) -> Void) {
        guard let channel else { return reply(-1) }
        channel.call(Kind.menu.rawValue, data) { answer in
            guard let answer, answer.count == 4, let out = WidgetRustRule.call(.decodeMenuReply, Array(answer), 4) else { return reply(-1) }
            var r = TelegramRustReader(out)
            guard let choice = r.i32(), r.offset == out.count else { return reply(-1) }
            reply(choice)
        }
    }
}

public enum WidgetRenderChannel {
    private static func header(_ message: IsolatedChannel.Message, frameSurface: Bool? = nil, prefix: Int, splitTail: Int = 0) -> [UInt8] {
        let body = message.body
        var input: [UInt8] = []
        input.reserveCapacity(20 + max(prefix, splitTail + 4))
        input.append(littleEndian: message.kind)
        input.append(message.reply != nil ? 1 : 0)
        input.append(littleEndian: UInt32(message.attachments.files.count))
        input.append(littleEndian: UInt32(message.attachments.surfaces.count))
        if let frameSurface { input.append(frameSurface ? 1 : 0) }
        input.append(littleEndian: UInt64(body.count))
        if splitTail > 0 {
            guard body.count >= 4 + splitTail else { return input }
            let i = body.startIndex
            let len = (Int(body[i]) << 24) | (Int(body[i + 1]) << 16) | (Int(body[i + 2]) << 8) | Int(body[i + 3])
            if len <= body.count - 4 - splitTail {
                input.append(contentsOf: body[i ..< i + 4])
                input.append(contentsOf: body[i + 4 + len ..< i + 4 + len + splitTail])
            }
        } else if prefix > 0 { input.append(contentsOf: body.prefix(prefix)) }
        return input
    }

    public static func receive(_ message: IsolatedChannel.Message, for service: WidgetRenderServiceXPC) -> Bool {
        guard let kind = WidgetRenderServiceChannel.Kind(rawValue: message.kind) else { return false }
        let input = header(message, prefix: kind == .open ? 0 : kind.replyBytes, splitTail: kind == .open ? 20 : 0)
        guard let out = WidgetRustRule.call(.decodeServiceChannel, input, kind.replyBytes) else { return false }
        var r = TelegramRustReader(out)
        let body = message.body
        switch kind {
        case .open:
            guard let reply = message.reply, let t = r.count(), let s = r.count(), let w = r.f64(), let sc = r.f64(), r.offset == out.count,
                  let theme = WidgetRustRule.text(body, 4, t), let settings = WidgetRustRule.slice(body, 24 + t, s) else { return false }
            service.open(theme: theme, width: w, scale: sc, settings: settings) { err in reply(IsolatedWriter.write { $0.put(err) { $0.put($1) } }) }
        case .prewarm:
            guard let w = r.f64(), let sc = r.f64(), r.offset == out.count else { return false }
            service.prewarm(width: w, scale: sc)
        case .load: service.load()
        case .send:
            guard let n = r.count(), r.offset == out.count, let json = WidgetRustRule.text(body, 4, n) else { return false }
            service.send(json)
        case .setTheme:
            guard let n = r.count(), r.offset == out.count, let theme = WidgetRustRule.text(body, 4, n) else { return false }
            service.setTheme(theme)
        case .setVisible:
            guard let v = r.u8(), v <= 1, r.offset == out.count else { return false }
            service.setVisible(v != 0)
        case .setSize:
            guard let w = r.f64(), let h = r.f64(), let sc = r.f64(), r.offset == out.count else { return false }
            service.setSize(width: w, height: h, scale: sc)
        case .setViewport:
            guard let top = r.f64(), let h = r.f64(), r.offset == out.count else { return false }
            service.setViewport(top: top, height: h)
        case .update:
            guard let n = r.count(), r.offset == out.count, let settings = WidgetRustRule.slice(body, 4, n) else { return false }
            service.update(settings: settings)
        case .input:
            guard let n = r.count(), r.offset == out.count, let event = WidgetRustRule.slice(body, 4, n) else { return false }
            service.input(event)
        case .ask:
            guard let reply = message.reply else { return false }
            service.ask(body, reply: reply)
        case .shown:
            guard let frame = r.i64(), r.offset == out.count else { return false }
            service.shown(frame: frame)
        case .destroy: service.destroy()
        }
        return true
    }

    public static func receive(_ message: IsolatedChannel.Message, for client: WidgetRenderClientXPC) -> Bool {
        guard let kind = WidgetRenderClientChannel.Kind(rawValue: message.kind) else { return false }
        let surface = message.attachments.surfaces.first as? PlatformFrameSurface
        let input = header(message, frameSurface: surface != nil, prefix: kind == .diag ? 0 : kind.replyBytes, splitTail: kind == .diag ? 4 : 0)
        guard let out = WidgetRustRule.call(.decodeClientChannel, input, kind.replyBytes) else { return false }
        var r = TelegramRustReader(out)
        let body = message.body
        switch kind {
        case .preparedMessage:
            guard let src = r.i64(), let n = r.count(), r.offset == out.count, let payload = WidgetRustRule.slice(body, 12, n) else { return false }
            client.preparedMessage(payload, sourceBytes: src)
        case .diag:
            guard let a = r.count(), let b = r.count(), r.offset == out.count,
                  let name = WidgetRustRule.text(body, 4, a), let detail = WidgetRustRule.text(body, 8 + a, b) else { return false }
            client.diag(name, detail: detail)
        case .reset: client.reset()
        case .surface:
            guard let surface, let slot = r.i32(), r.offset == out.count else { return false }
            client.surface(slot, surface: surface)
        case .frame:
            guard let n = r.i64(), let slot = r.i32(), let w = r.f64(), let h = r.f64(), let top = r.f64(), let sizes = r.i64(), r.offset == out.count else { return false }
            client.frame(n, slot: slot, width: w, height: h, top: top, sizes: sizes)
        case .state:
            guard let n = r.count(), r.offset == out.count, let state = WidgetRustRule.slice(body, 4, n) else { return false }
            client.state(state)
        case .surfaces:
            guard let n = r.count(), r.offset == out.count, let surfaces = WidgetRustRule.slice(body, 4, n) else { return false }
            client.surfaces(surfaces)
        case .menu:
            guard let reply = message.reply else { return false }
            client.menu(body) { choice in reply(IsolatedWriter.write { $0.put(Int32(truncatingIfNeeded: choice)) }) }
        }
        return true
    }
}
