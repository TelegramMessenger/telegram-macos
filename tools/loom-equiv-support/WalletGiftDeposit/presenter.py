from pathlib import Path
import runpy

WALLET = runpy.run_path(str(Path(__file__).resolve().parents[1] / "WalletUI/wallet_fixture.py"))
CURRENCY_FILES = WALLET["CURRENCY_FILES"]
currency_source = WALLET["currency_source"]

extra_paths = CURRENCY_FILES


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    presenter = (source / "WalletGiftDepositConfirmationLoomLibrary.swift").read_text()
    output = destination / "WalletGiftDepositPresenter.swift"
    output.write_text("\n".join([
        "import LoomCore\nimport LoomTelegram\nimport SwiftSignalKit",
        currency_source(repo),
        presenter[presenter.index("func walletGiftDepositLoomLibrary("):],
    ]))
    return [output, source / "Strings+WalletUI.swift"]
