import LoomCore

public enum LoomEmojiCommand {
    case visibility(String), focus(Bool)
    case insert(String, String), custom(String, String, Int32?, String), large(String, String)
    case copy(String, String, String, Bool), peek(String), drag(String, String, Bool)
    case openSet(String), exportSet(String, String), exportItem(String, String), close

    static func decode(_ name: String, _ args: [Value]) -> Self? {
        if name == "emojiPanel.closeMediaPicker" { return args.isEmpty ? .close : nil }
        if name == "emojiPanel.focusMediaSearch", args.count == 1, case let .bool(focused)? = args.first { return .focus(focused) }
        guard let key = args.first?.asString, key.utf8.count <= 4096 else { return nil }
        var tail = args.dropFirst()
        switch (name, args.count) {
        case ("emojiPanel.mediaVisibility", 1): return .visibility(key)
        case ("emojiPanel.openEmojiSet", 1): return .openSet(key)
        case ("emojiPanel.peekEmoji", 1): return .peek(key)
        case ("emojiPanel.insertEmoji", 2): return args.last?.asString.map { .insert(key, $0) }
        case ("emojiPanel.sendLargeReaction", 2): return args.last?.asString.map { .large(key, $0) }
        case ("emojiPanel.exportSetAsset", 2): return args.last?.asString.map { .exportSet(key, $0) }
        case ("emojiPanel.exportMediaAsset", 2): return args.last?.asString.map { .exportItem(key, $0) }
        case ("emojiPanel.insertCustomEmoji", 4):
            guard let pack = tail.popFirst()?.asString, let id = args.last?.asString else { return nil }
            let rawTimeout = tail.popFirst() ?? .null, timeout = rawTimeout.asInt.flatMap(Int32.init(exactly:))
            guard rawTimeout == .null || timeout != nil else { return nil }
            return .custom(key, pack, timeout, id)
        case ("emojiPanel.copyPackEmoji", 4):
            guard let pack = tail.popFirst()?.asString, let text = tail.popFirst()?.asString, case let .bool(animated)? = args.last else { return nil }
            return .copy(key, pack, text, animated)
        case ("emojiPanel.dragEmoji", 5):
            guard let id = tail.popFirst()?.asString, case let .bool(ended)? = args.last else { return nil }
            return .drag(key, id, ended)
        default: return nil
        }
    }

    public static func install(_ libraries: LoomLibraries, time: @escaping () -> Double, controlClick: @escaping () -> Bool,
                               selection: @escaping (@escaping (Value) -> Void) -> () -> Void,
                               perform: @escaping (Self, LoomCall) -> Void) {
        libraries.implement("emojiPanel.mediaTime") { _ in .double(time()) }
        libraries.implement("emojiPanel.isControlClick") { _ in .bool(controlClick()) }
        libraries.implementSource("emojiPanel.mediaSelection") { _, _, update in selection(update) }
        for name in ["mediaVisibility", "focusMediaSearch", "openEmojiSet",
                     "insertEmoji", "insertCustomEmoji", "sendLargeReaction", "peekEmoji", "dragEmoji", "copyPackEmoji", "exportSetAsset",
                     "exportMediaAsset", "closeMediaPicker"] {
            let action = "emojiPanel." + name
            libraries.implementAction(action) { args, call in
                if let command = decode(action, args) { perform(command, call) }
            }
        }
    }
}
