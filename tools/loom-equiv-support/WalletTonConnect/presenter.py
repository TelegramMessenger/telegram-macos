from pathlib import Path
import runpy

WALLET = runpy.run_path(str(Path(__file__).resolve().parents[1] / "WalletUI/wallet_fixture.py"))
factories = {"wallet.tonconnect": "walletTonConnectExamples", "wallet.tonconnect.preview": "walletTonConnectPreviewExamples"}
extra_paths = [*WALLET["CURRENCY_FILES"], "packages/WalletUI/Sources/WalletUI/WalletController.swift"]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / "WalletTonConnectLoomLibrary.swift").read_text()
    support = (source / "WalletControllerSupport.swift").read_text()
    transfer = (source / "WalletTransferPresentation.swift").read_text()
    controller = section((source / "WalletController.swift").read_text(), "public func WalletTonConnectController(", "\n}")
    if 'let state: [String: Value]' in controller:
        initial_state = section(controller, 'let state: [String: Value]', '    let modal =') + 'return state'
    elif 'state: [' in controller:
        initial_state = 'return ' + section(controller, 'state: [', ',\n').removeprefix('state: ')
    else:
        initial_state = "return [:]"
    output = destination / "WalletTonConnectPresenter.swift"
    output.write_text("\n".join([
        "import Foundation\nimport LoomCore",
        WALLET["currency_source"](repo),
        section(transfer, "public struct WalletTransferPresentation", "    public let request:"),
        "    let request: WalletContext.TonConnectOperationRequest\n    let walletState: WalletContext.State?",
        "    var signingContent: SigningContent? { request.signing }\n    var previewItems: [PreviewItem] { request.items }",
        section(transfer, "    public var submissionText:" if "    public var submissionText:" in transfer else "    var submissionDate:", "    @available(macOS"), "}",
        transfer[transfer.index("private func normalizedTonConnectNanograms"):],
        section(support, "enum WalletTransferPreviewIconKind", "@available"),
        section(support, "func walletTransferPreviewRowContent", "@available") if "func walletTransferPreviewRowContent" in support else "",
        "extension WalletTonConnectLoomSession {",
        section(swift, "    var acceptTitle:", "    var headerTitle:", "    private func makeHeaderImage") if "    var acceptTitle:" in swift else "",
        section(swift, "    var headerTitle:", "    private func makeHeaderImage") if "    var headerTitle:" in swift else "",
        section(swift, "    func record()", "    var transferCard:", "    func approve()"),
        section(swift, "    static func signingRecord", "    func approve()"), "}",
        "func initialHeader(_ session: WalletTonConnectLoomSession) -> [String: Value] {", initial_state, "}",
    ]))
    return [output, source / "Strings+WalletUI.swift"]
