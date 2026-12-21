import LoomCore

public enum LoomMediaCommand {
    case visibility(String), scroll(String, String, Value, String), top, restore(Value?, Double)
    case send(String, String, Bool, Bool), premium(String), openSet(String), openMediaSet(String)
    case favoriteLimit, createSticker, drag(String, Bool), pin(String), peek

    static func decode(_ name: String, _ args: [Value]) -> Self? {
        var decoder = AppDataDecoder(args)
        func key(_ value: Value) -> String? {
            guard let key = value.asString, key.utf8.count <= 1024 else { return nil }
            return key
        }
        switch name {
        case "app.mediaVisibility": return args.count == 1 ? key(decoder.value()).map(Self.visibility) : nil
        case "app.scrollMedia":
            guard args.count == 4, let header = key(decoder.value()), let section = key(decoder.value()), let event = args.last.flatMap(key), !event.isEmpty else { return nil }
            return .scroll(header, section, decoder.value(), event)
        case "app.mediaToTop": return args.isEmpty ? .top : nil
        case "app.restoreMedia":
            guard args.count == 1 else { return nil }
            let state = decoder.value()
            if state == .null { return .restore(nil, 0) }
            guard case let .record(fields) = state, let key = fields["key"], let offset = fields["offset"]?.asFiniteDouble else { return nil }
            return .restore(key, offset)
        case "app.sendSticker":
            guard args.count == 4, let media = key(decoder.value()), let pack = key(decoder.value()), case let .bool(silent) = decoder.value(), case let .bool(scheduled) = decoder.value() else { return nil }
            return .send(media, pack, silent, scheduled)
        case "app.previewPremiumSticker": return args.count == 1 ? key(decoder.value()).map(Self.premium) : nil
        case "app.openStickerSet": return args.count == 1 ? key(decoder.value()).map(Self.openSet) : nil
        case "app.openMediaSet": return args.count == 1 ? key(decoder.value()).map(Self.openMediaSet) : nil
        case "app.favoriteLimit": return args.isEmpty ? .favoriteLimit : nil
        case "app.createSticker": return args.isEmpty ? .createSticker : nil
        case "app.pinMedia": return args.count == 1 ? key(decoder.value()).map(Self.pin) : nil
        case "app.dragMedia":
            guard args.count == 2, let id = key(decoder.value()), case let .bool(ended) = decoder.value() else { return nil }
            return .drag(id, ended)
        case "ui.peekMedia": return args.isEmpty ? .peek : nil
        default: return nil
        }
    }

    public static let actions = ["app.mediaVisibility", "app.scrollMedia", "app.mediaToTop", "app.restoreMedia", "app.sendSticker",
        "app.previewPremiumSticker", "app.openStickerSet", "app.openMediaSet", "app.favoriteLimit", "app.createSticker", "app.dragMedia", "app.pinMedia", "ui.peekMedia"]

    public static func install(_ libraries: LoomLibraries, host: any LoomMediaViewport) {
        for name in actions {
            libraries.implementAction(name) { args, call in
                if let command = decode(name, args) { host.perform(command, call) }
            }
        }
        libraries.implementSource("app.mediaReleased") { _, _, emit in
            host.observeRelease { active, key, offset in
                let position: Value = key.map { ["key": $0, "offset": .double(offset)] } ?? .null
                emit(active ? ["active": true, "position": position] : ["active": false])
            }
        }
        libraries.implementSource("app.mediaViewport") { args, call, emit in
            guard args.count == 2, case let .bool(includeOffset)? = args.last else { return {} }
            let position = host.viewport(call, scrolled: call.previous?.first != args.first)
            emit(position.map { ["key": $0.0, "offset": includeOffset ? .double($0.1) : .null] } ?? .null)
            return {}
        }
    }
}

public protocol LoomMediaViewport: AnyObject {
    func observeRelease(_ update: @escaping (Bool, Value?, Double) -> Void) -> () -> Void
    func viewport(_ call: LoomCall, scrolled: Bool) -> (Value, Double)?
    func perform(_ command: LoomMediaCommand, _ call: LoomCall)
}
