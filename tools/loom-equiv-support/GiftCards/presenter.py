def fixture_sources(repo, source, files, destination):
    library, options = [(source / name).read_text() for name in files]

    def section(text, start, *ends):
        begin = text.index(start)
        stops = [text.find(end, begin + len(start)) for end in ends]
        return text[begin:min(stop for stop in stops if stop >= 0)]

    def function(text, start, indent):
        begin = text.find(start)
        if begin < 0:
            return ""
        end = "\n" + " " * indent + "}"
        return text[begin:text.index(end, begin) + len(end)] + "\n"

    option = section(options, "        public enum TypeValue", "        public static func initialize")
    option += function(options, "        public var height:", 8)
    option += function(options, "        public init(file: TelegramMediaFile?", 8)
    fixture = "import Cocoa\nimport LoomCore\nimport LoomUI\n"
    if "extension TelegramMediaFile {" in options:
        fixture += section(options, "extension TelegramMediaFile {", "extension GiftOptionsRowItem.Option", "public enum GiftOptionsRowItem")
    if "extension GiftOptionsRowItem.Option {" in options:
        fixture += section(options, "extension GiftOptionsRowItem.Option {", "public enum GiftOptionsRowItem")
    fixture += "enum GiftOptionsRowItem {\n    static let tileSurfaceInset: CGFloat = 1\n    struct Option {\n" + option + "}\n}\n"
    fixture += "final class GiftCardsLoom {\n"
    fixture += section(library, "    private struct Card {", "    private struct PillText", "    private weak var context")
    fixture += "    private var cards: [String: Card] = [:]\n    private let backdrops = FixtureBackdrops()\n"
    if "    private static let cardRecordShape" in library:
        fixture += section(library, "    private static let cardRecordShape", "    public init(", "    public func reset(")
    fixture += section(library, "    public func record(_ option:", "    private func priceLabel(", "    static func alternateStarsLayout(", "    private func price(_ option:", "    public var layers:")
    fixture += function(library, "    private func price(_ option:", 4)
    fixture += section(library, "    private static let hexLookup:", "    private static let fontSemibold11", "    private static func weight(", "    private static func spans(")
    fixture += "}\n"
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture.replace("public ", ""))
    return [result, source / "Strings+StarsUI.swift"]


factories = {
    "stars.gifting": "giftingCardExamples",
    "stars.marketplace": "craftingCardExamples",
    "stars.select_gifts": "selectionCardExamples",
}
