extra_paths = ["packages/LoomNative/Sources/LoomNative/Presentation/Markdown.swift",
               "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
               "packages/TelegramUtils/Sources/TelegramUtils/AppConstants.swift",
               "packages/TelegramUtils/Sources/TelegramUtils/CurrencyConstants.swift"]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    auction = code[code.index("    struct Auction:"):code.index("    struct Capabilities")]
    presenter = code[code.index("    private static func record("):code.index("    private static func tableLayout(")]
    bindings = code[code.index('        libraries.implement("StarAuctionPreview.countdown")'):code.index('        libraries.implement("StarAuctionPreview.tableLayout")')]
    extensions = (repo / extra_paths[1]).read_text()
    formatter = extensions[extensions.index("public extension Formatter {\n    static let withSeparator"):
                           extensions.index("public extension String {", extensions.index("var formattedWithSeparator:"))]
    constants = [line for path in extra_paths[2:] for line in (repo / path).read_text().splitlines()
                 if line.startswith(("public let clown:", "public let clown_space:", "public let TINY_SPACE ="))]
    fixture = "import AppKit\nimport LoomCore\nimport LoomTelegram\n" + formatter + "\n".join(constants) + """
enum Star_AuctionPreviewLoomLibrary {
""" + auction + presenter + """
    static func fixture(gift: StarGift.Gift?, auction: Auction?) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("StarAuctionPreview.state") { _, _, update in
            update(record(gift: gift, auction: auction, timeDifference: 0))
            return {}
        }
""" + bindings + "        return libraries\n    }\n}\n"
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture)
    markdown = destination / "AuctionMarkdown.swift"
    markdown.write_text((repo / extra_paths[0]).read_text().replace("import ColorPalette", ""))
    return [result, markdown, source / "Strings+StarsUI.swift"]
