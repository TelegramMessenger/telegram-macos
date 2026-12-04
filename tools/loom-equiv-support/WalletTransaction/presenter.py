from pathlib import Path
import runpy

WALLET = runpy.run_path(str(Path(__file__).resolve().parents[1] / "WalletUI/wallet_fixture.py"))
CURRENCY_FILES = WALLET["CURRENCY_FILES"]
currency_source = WALLET["currency_source"]
section = WALLET["section"]

extra_paths = CURRENCY_FILES


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    details = (source / "WalletDetailsLoomLibrary.swift").read_text()
    formatting = (source / "WalletFormat.swift").read_text()
    output = destination / "WalletDetailsPresenter.swift"
    output.write_text("\n".join([
        "import AppKit\nimport LoomCore\nimport LoomUI\nimport LoomTelegram",
        section(details, "enum WalletDetailsLoomLibrary", "@available(macOS 10.15, *)\nextension"),
        section(formatting, "public func walletAddressGroups", "func walletPreviousWalletAddressText"),
    ]))
    tx = (source / "WalletTransactionLoomLibrary.swift").read_text()
    row = (source / "WalletTransactionRowItem.swift").read_text()
    record = tx[tx.index("    static func record("):tx.index("    static func make(", tx.index("    static func record("))]
    fields = section(record, '            "ready": .bool(true)', "        ])")
    presenter = destination / "TransactionPresenter.swift"
    presenter.write_text("\n".join([
        "import AppKit\nimport LoomCore", currency_source(repo),
        section(tx, "public func walletTransactionComment", "@available"),
        section(tx, "func walletTransactionCounterparty", "private func walletTransactionExplorerHash"),
        section(tx, "func walletCommentPrivacyDescription", "@available"),
        section(tx, "func walletPreviewAmount", "@available"),
        section(row, "func walletOnchainGiftActionTitle(", "@available(macOS 10.15, *)\nfunc walletTransactionCollectibleKindText").replace("StarGift.UniqueGift.Owner", "WalletContext.Owner"),
        section(tx, "private func walletTransactionGiftOperation(", "@available") if "private func walletTransactionGiftOperation(" in tx else "",
        section(tx, "func walletTransactionGiftStatus", "@available") if "func walletTransactionGiftStatus" in tx else "",
        "func transactionRecord(transaction: WalletContext.Transaction, state: FixtureState, subject: Subject, origin: Origin, isPreview: Bool, usesGiftReceipt: Bool, usesCollectibleModalHeader: Bool, fee: Int, namedOwner: Bool) -> Value {",
        "let giftAction = transaction.onchainGiftAction, displayedDirection = transaction.direction",
        "let showsTransactionDetails = !isPreview || state.previewOperation.isTerminal, heroCollectible = transaction.collectible",
        "let amountAppearanceRevision = 0, longComment = LongComment(), environment = FixtureEnvironment()",
        "let walletAddress: String? = nil, myPeer: FixturePeer? = namedOwner ? FixturePeer() : nil, myPeerId: FixtureID? = namedOwner ? FixtureID() : nil",
        section(record, "        let headerOperation" if "let headerOperation" in record else "        let headerTitle", "        let amountValue"),
        section(record, "        let isCommentEncrypted", "        var feeText"),
        'let feeText: String? = fee == 1 ? "0.123" : nil, feeFiat: String? = nil, feeIsFree = fee == 2, feeIsLoading = fee == 3',
        section(record, "        var usesTelegramName" if "var usesTelegramName" in record else "        let counterpartyValue", "        var explorerUrl"),
        section(record, "        let primaryButton", "        let canEdit"),
        "let canEdit = state.previewOperation == .ready || state.previewOperation == .preparing, wideCollectible = usesCollectibleModalHeader && !usesGiftReceipt, showsAmount = false",
        'let amountValue: Value = .null, explorerUrl = "", showsWhatIsGramMenu = false',
        "return .record([", fields, "])\n}",
    ]))
    return [output, presenter, source / "WalletDetailsTableRowItem.swift", source / "Strings+WalletUI.swift"]
