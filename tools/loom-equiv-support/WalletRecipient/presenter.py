import re


extra_paths = [
    "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift",
    "packages/WalletUI/Sources/WalletUI/WalletRecipient*.swift",
]


def declarations(text, names):
    result = []
    for name in names:
        match = re.search(r"^( *)[^\n]*(?:func|struct) " + name + r"\b[^\n]*\{\n.*?^\1\}", text, re.M | re.S)
        if match:
            result.append(match.group())
    return "\n".join(result)


def fixture_sources(repo, source, files, destination):
    library, model, formatter, send = [(source / name).read_text() for name in files]
    old_no_results = source / "WalletRecipientNoResultsItem.swift"
    no_results = old_no_results.read_text() if old_no_results.is_file() else ""
    avatar = (repo / extra_paths[0]).read_text()
    constants = [line for line in (model + formatter).splitlines()
                 if line.startswith(("private let walletExpandedPeersLimit", "public let walletAddressLength",
                                     "private let invalidAddressCharacters", "private let recipientInputCharacters"))]
    start = library.index("    static func record(")
    end = min(library.index(marker, start) for marker in ("    static func images()", "    private static func flippedVertically(", "\n}") if marker in library[start:])
    helpers = library[start:end]
    base = "canMoveToGifts: Bool" in helpers
    setup = ("WalletRecipientLoomLibrary.implementPure(libraries, canMoveToGifts: mode.giftForMove(restrictsTrading: restricted) != nil, canDeposit: { deposit != nil })"
             if base else "WalletRecipientLoomLibrary.implementPure(libraries, depositAddress: { deposit })")
    initial = "initialState(parsed)" if base else "initialState(parsed, mode: mode, restrictsTrading: restricted)"
    record = "record(state, avatars: LoomPeerAvatars())" if "record(_ state: WalletRecipientState, avatars:" in helpers else "record(state)"
    def reply(action):
        start = library.index(f'        libraries.implementAction("walletRecipient.{action}")')
        return library[start:library.index("\n        }", start) + len("\n        }")]

    pieces = [
        "import Foundation\nimport LoomCore\nimport LoomTelegram", *constants,
        declarations(model, ["WalletRecipientState", "walletSendIsTonDomainCandidate", "recipientQuery",
                             "walletRecipientSearchPeers", "walletMatchingPeers", "walletPeerStatus",
                             "walletShowsNoRecipientResults", "walletRecipientAddressLooksInvalid"]),
        model[model.index("enum WalletRecipientMode:"):model.index("\n}", model.index("enum WalletRecipientMode:")) + 2],
        declarations(no_results, ["walletRecipientQueryLooksLikeAddress"]),
        declarations(formatter, ["formatTonAddress", "walletFilteredRecipientInput", "isValidTonAddress"]),
        declarations(send, ["WalletParsedRecipient", "walletParseRecipient"]),
        "extension LoomPeerAvatars {", next(line for line in avatar.splitlines() if "static let prefix =" in line),
        declarations(avatar, ["name"]), "}",
        "enum WalletRecipientLoomLibrary {", helpers, "}",
        "func recipientSlots(_ query: String, mode: WalletRecipientMode, restricted: Bool) -> [String: Value] {",
        "let parsed = walletParseRecipient(query)", "return WalletRecipientLoomLibrary." + initial + "\n}",
        "func recipientLibrary(_ state: WalletRecipientState, mode: WalletRecipientMode, restricted: Bool, deposit: String?) -> LoomLibraries {",
        "let libraries = LoomLibraries([LoomTelegramLibraries.walletRecipient])", setup,
        'libraries.implementSource("walletRecipient.state") { _, _, update in',
        "update(WalletRecipientLoomLibrary." + record + ")", "return {}\n}",
        reply("submit"), reply("close"), "return libraries\n}",
    ]
    destination.mkdir(parents=True, exist_ok=True)
    path = destination / "WalletRecipientPresenter.swift"
    path.write_text("\n".join(pieces))
    return [path]
