import LoomCore

public enum LoomEmojiCommand {
    case visibility(String), scroll(String), focus(Bool), reveal(String)
    case insert(String, String), custom(String, String, Int32?, String), large(String, String)
    case copy(String, String, String, Bool), peek(String), drag(String, String, Bool)
    case openSet(String), exportSet(String, String), exportItem(String, String), close

    static func decode(_ name: String, _ args: [Value]) -> Self? {
        if name == "app.closeMediaPicker" { return args.isEmpty ? .close : nil }
        if name == "app.focusMediaSearch", args.count == 1, case let .bool(focused)? = args.first { return .focus(focused) }
        guard let key = args.first?.asString, key.utf8.count <= 4096 else { return nil }
        var tail = args.dropFirst()
        switch (name, args.count) {
        case ("app.mediaVisibility", 1): return .visibility(key)
        case ("app.scrollMediaSection", 1): return .scroll(key)
        case ("app.revealMediaSection", 1): return .reveal(key)
        case ("app.openEmojiSet", 1): return .openSet(key)
        case ("app.peekEmoji", 1): return .peek(key)
        case ("app.insertEmoji", 2): return args.last?.asString.map { .insert(key, $0) }
        case ("app.sendLargeReaction", 2): return args.last?.asString.map { .large(key, $0) }
        case ("app.exportSetAsset", 2): return args.last?.asString.map { .exportSet(key, $0) }
        case ("app.exportMediaAsset", 2): return args.last?.asString.map { .exportItem(key, $0) }
        case ("app.insertCustomEmoji", 4):
            guard let pack = tail.popFirst()?.asString, let id = args.last?.asString else { return nil }
            let rawTimeout = tail.popFirst() ?? .null, timeout = rawTimeout.asInt.flatMap(Int32.init(exactly:))
            guard rawTimeout == .null || timeout != nil else { return nil }
            return .custom(key, pack, timeout, id)
        case ("app.copyPackEmoji", 4):
            guard let pack = tail.popFirst()?.asString, let text = tail.popFirst()?.asString, case let .bool(animated)? = args.last else { return nil }
            return .copy(key, pack, text, animated)
        case ("app.dragEmoji", 5):
            guard let id = tail.popFirst()?.asString, case let .bool(ended)? = args.last else { return nil }
            return .drag(key, id, ended)
        default: return nil
        }
    }

    public static func install(_ libraries: LoomLibraries, time: @escaping () -> Double, controlClick: @escaping () -> Bool,
                               selection: @escaping (@escaping (Value) -> Void) -> () -> Void,
                               section: @escaping (Double, LoomCall) -> Value, perform: @escaping (Self, LoomCall) -> Void) {
        libraries.implement("app.mediaTime") { _ in .double(time()) }
        libraries.implement("app.isControlClick") { _ in .bool(controlClick()) }
        libraries.implementSource("app.mediaSelection") { _, _, update in selection(update) }
        libraries.implementSource("app.visibleMediaSection") { args, call, update in
            if let offset = args.first?.asFiniteDouble { update(section(offset, call)) }
            return {}
        }
        for name in ["mediaVisibility", "scrollMediaSection", "focusMediaSearch", "revealMediaSection", "openEmojiSet",
                     "insertEmoji", "insertCustomEmoji", "sendLargeReaction", "peekEmoji", "dragEmoji", "copyPackEmoji", "exportSetAsset",
                     "exportMediaAsset", "closeMediaPicker"] {
            let action = "app." + name
            libraries.implementAction(action) { args, call in
                if let command = decode(action, args) { perform(command, call) }
            }
        }
    }
}
