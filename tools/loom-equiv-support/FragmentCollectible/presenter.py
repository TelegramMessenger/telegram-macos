utils = "packages/TelegramUtils/Sources/TelegramUtils/"
extra_paths = [utils + "PeerDisplay.swift", utils + "Strings+TelegramUtils.swift"]


def fixture_sources(repo, source, files, destination):
    presenter = source / files[0]
    swift = presenter.read_text()
    start = swift.index("            let info = data.collectibleItemInfo")
    ends = ("            return {}", '        libraries.implementAction("collectible.copy")')
    end = min(swift.index(marker, start) for marker in ends if marker in swift[start:])
    projection = swift[start:end]
    projection = projection.replace("stringForMediumDate(timestamp: info.purchaseDate)", "info.date")
    projection = projection.replace("formatCurrencyAmount(info.cryptoCurrencyAmount, currency: info.cryptoCurrency).prettyCurrencyNumber", "info.crypto")
    projection = projection.replace("formatCurrencyAmount(info.currencyAmount, currency: info.currency).prettyCurrencyNumber", "info.fiat")
    peer_title = ""
    if ".displayTitle" in projection:
        peer_display = (repo / extra_paths[0]).read_text()
        title_start = peer_display.index("    public var displayTitle: String {")
        title_ends = ("        case let filter as TelegramFilterCategory:", "        case let repost as TelegramStoryRepostPeerObject:", "        default:")
        title_end = min(peer_display.index(marker, title_start) for marker in title_ends if marker in peer_display[title_start:])
        strings = (repo / extra_paths[1]).read_text().splitlines()
        author_hidden = next(line for line in strings if "static var authorHidden:" in line)
        deleted_user = next(line for line in strings if "static var deletedUser:" in line)
        peer_title = "\n".join([
            "import Localization",
            "private enum L {",
            "    enum chatList {", author_hidden, "    }",
            "    enum peer {", deleted_user, "    }",
            "}",
            "extension Peer {",
            peer_display[title_start:title_end].replace("public var", "var").rstrip(),
            '        default: return " "',
            "        }",
            "    }",
            "}",
            "",
        ])
    result = destination / presenter.name
    destination.mkdir(exist_ok=True)
    result.write_text(
        "import LoomCore\nimport LoomTelegram\n" + peer_title
        + "func collectibleFixtureLibrary(data: CollectibleData, context: CollectibleContext) -> LoomLibraries {\n"
        "    let libraries = LoomLibraries([LoomTelegramLibraries.collectible])\n"
        '    libraries.implementSource("collectible.info") { _, _, update in\n'
        + projection + "        return {}\n    }\n    return libraries\n}\n"
    )
    return [result]
