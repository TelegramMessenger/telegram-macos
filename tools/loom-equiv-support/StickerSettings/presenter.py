factories = {
    "stickers.featured": "featuredStickerExamples",
    "stickers.archived": "archivedStickerExamples",
    "stickers.customEmoji": "customEmojiExamples",
}


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    output = destination / "StickerSettingsRecords.swift"
    texts = [(source / name).read_text() for name in files]
    records = [section(text, "enum ", "    static func make(") + "}" for text in texts]
    custom_source = section(texts[2], "                let entries =", "\n            })")
    custom_projection = custom_source.split("\n", 1)[1]
    output.write_text(
        "import Foundation\nimport LoomCore\n\n" + "\n\n".join(records) + "\n\n"
        "func publishCustomEmoji(_ entries: [ItemCollectionInfoEntry], files: LoomStickerFiles?, update: (Value) -> Void) {\n"
        "    typealias Pack = CustomEmojiLoomLibrary.Pack\n"
        + "\n".join(line.removeprefix("            ") for line in custom_projection.splitlines())
        .replace("update(record(", "update(CustomEmojiLoomLibrary.record(")
        + "\n}\n"
    )
    return [output]
