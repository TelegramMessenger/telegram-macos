extra_paths = [
    "packages/InlineStickerLayer/Sources/InlineStickerLayer/EmbeddedText.swift",
    "packages/InputTextView/Sources/InputTextView/LoomRichInputControl.swift",
    "packages/InputView/Sources/InputView/ChatTextInputAttribute.swift",
    "packages/TelegramUtils/Sources/TelegramUtils/AppConstants.swift",
]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()
    embedded, rich, attribute, constants = [(path.parents[4] / name).read_text() for name in extra_paths]

    def between(text, start, end):
        return text[text.index(start):text.index(end, text.index(start))]

    code = "import AppKit\nimport LoomCore\nimport LoomTelegram\n"
    code += next(line for line in constants.splitlines() if "let clown:" in line) + "\n"
    code += between(attribute, "public final class TextInputTextCustomEmojiAttribute:", "public protocol EmbeddedCustomEmojiAttributeValue")
    code += "extension NSAttributedString {\n" + between(embedded, "    static func makeAnimated(", "    static func embedded(") + "}\n"
    code += "enum LoomRichText {\n" + between(rich, "    public static func records(_ attributes:", "    public static func records(_ entities:")
    code += between(rich, "    private static func record(", "        case let .bold")
    code += next(line for line in rich.splitlines() if "return make(\"customEmoji\"" in line) + "\n        }\n    }\n}\n"
    code += "enum ChannelReactionsLoomLibrary {\n"
    code += between(source, "    static func initialState(", "    static func make(context:")
    code += "}\n"
    if "static func initialDraft(" in source:
        invocation = "let state = ChannelReactionsLoomLibrary.initialState(allowed: allowed, available: available, maximum: maximum, limit: limit, paid: paid)"
        functions = "[:]"
    else:
        invocation = "let state = ChannelReactionsLoomLibrary.initialState(allowed: allowed, maximum: maximum, limit: limit, paid: paid)"
        functions = '["channelReactions.available": ChannelReactionsLoomLibrary.availableValue(available)]'
    code += """
func fixture(_ allowed: PeerAllowedReactions?, _ available: AvailableReactions, _ maximum: Int32?, _ limit: Int32, _ paid: Bool?) -> (state: [String: Value], functions: [String: Value]) {
    """ + invocation + "\n    return (state, " + functions + ")\n}\n"
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text(code)
    return [result]
