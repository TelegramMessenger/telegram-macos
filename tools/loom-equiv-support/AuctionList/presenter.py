extra_paths = ["packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
               "packages/TelegramUtils/Sources/TelegramUtils/AppConstants.swift",
               "packages/TelegramUtils/Sources/TelegramUtils/CurrencyConstants.swift"]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    formatters = (repo / extra_paths[0]).read_text()
    start = formatters.index("public extension Formatter {\n    static let withSeparator")
    end = formatters.index("public extension String {", start)
    constants = [line for path in extra_paths[1:] for line in (repo / path).read_text().splitlines()
                 if line.startswith(("public let clown:", "public let clown_space:", "public let TINY_SPACE ="))]
    presenter = code[code.index("    static func record("):code.index("    static func make(")]
    bindings = code.split("update(state(items", 1)[1].split("return {}\n        }\n", 1)[1].split('        libraries.implement("auctionList.countdown")', 1)[0]
    fixture = """import Foundation
import LoomCore
import LoomTelegram

struct AuctionListGift {
    var id: Int64
    var title: String?
    var file: String
}

enum LoomStickerFiles {
    static func name(_ file: String) -> String { file }
}
""" + formatters[start:end] + "\n".join(constants) + "\nenum StarAuctionListLoomLibrary {\n"
    item = code[code.index("    struct Item:"):code.index("    static func items(")]
    fixture += item.replace("Item: Equatable", "Item").replace("StarGift.Gift", "AuctionListGift").replace("EnginePeer.Id?", "Int64?")
    fixture += presenter + """    static func fixture(_ items: [Item]) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auctionList.state") { _, _, update in
            update(state(items, timeDifference: 0))
            return {}
        }
""" + bindings + "        return libraries\n    }\n}\n"
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture)
    return [result, source / "Strings+StarsUI.swift"]
