from pathlib import Path
import re
import runpy

WALLET = runpy.run_path(str(Path(__file__).resolve().parents[1] / "WalletUI/wallet_fixture.py"))
extra_paths = [
    *WALLET["CURRENCY_FILES"],
    "packages/WalletUI/Sources/WalletUI/WalletAmountRowItem.swift",
    "packages/WalletUI/Sources/WalletUI/WalletTransactionLoomLibrary.swift",
]


def declarations(source, names, indent=""):
    result = []
    for name in names:
        start = re.search(rf"^{indent}(?:(?:public|private|static) )*(?:func|enum|struct|var) {name}\b", source, re.M)
        if start:
            end = re.search(rf"^{indent}\}}$", source[start.start():], re.M)
            result.append(source[start.start():start.start() + end.end()])
    return "\n".join(result)


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / files[0]).read_text()
    amount = (source / "WalletAmountRowItem.swift").read_text()
    transaction = (source / "WalletTransactionLoomLibrary.swift").read_text()
    output = destination / "WalletSendPresenter.swift"
    output.write_text("\n".join([
        "import LoomCore", WALLET["currency_source"](repo),
        declarations(amount, ["WalletSendInputMode", "walletAmountDecimalSeparator", "walletAmountGrouped", "walletSendInputText"]),
        declarations(transaction, ["walletTransactionComment"]),
        declarations(swift, [
            "WalletSendAmountSource", "WalletSendState", "WalletSendLinkedPeer", "WalletSendFeeRequest",
            "WalletSendFeeEstimate", "walletSendFeeRequest", "walletSendIsSelfTransfer", "walletSendFeesAreCovered",
            "walletShouldSendAll", "walletSendIsInsufficient", "walletCanSend", "walletSendShowsFee",
            "WalletSendFeeDisplay", "walletSendFeeDisplay",
        ]),
        "extension WalletSendLoomLibrary {",
        declarations(swift, ["formattedInputText", "fiatButtonAmount", "buttonSubtitle", "record"], "    "),
        "}",
    ]))
    return [output, source / "Strings+WalletUI.swift"]
