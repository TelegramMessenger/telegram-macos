from pathlib import Path

factories = {"stars.gift.transfer.header": "transferHeaderExamples", "wallet.giftReview": "reviewHeaderExamples"}
extra_paths = ["packages/StarsUI/Sources/StarsUI/TransferUniqueGiftHeader.swift"]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    header = (repo / extra_paths[0]).read_text()
    types = header[header.index("    public enum TransferType"):header.index("    private(set) var inputs")]
    keys = code[code.index("    static let documentId"):code.index("    static func images(")]
    presenter = code[code.index("    struct Inputs {"):code.index("    struct Ribbon {")]
    fixture = ("import AppKit\nimport LoomCore\nenum TransferUniqueGiftHeaderItem {\n" + types +
               "}\nenum GiftTransferHeaderLoomLibrary {\n" + keys + presenter + """
    struct Ribbon {
        let artKey = "ribbon"
        let textKey: String
        init(gift: StarGift.UniqueGift) { textKey = "ribbon.\\(gift.number)" }
    }
}
""")
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture)
    return [result, source / "Strings+StarsUI.swift", Path(__file__).resolve().parents[1] / "GiftTransferConfirm/Models.swift"]
