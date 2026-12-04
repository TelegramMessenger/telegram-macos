from pathlib import Path
import re
import runpy

wallet = runpy.run_path(str(Path(__file__).resolve().parents[1] / "WalletUI/wallet_fixture.py"))
behavior_path = "packages/WalletUI/Sources/WalletUI/WalletUIBehavior.swift"
extra_paths = [*wallet["CURRENCY_FILES"], behavior_path]


def declaration(source, prefix):
    indent = prefix[:len(prefix) - len(prefix.lstrip())]
    match = re.search("^" + re.escape(prefix) + r"[^\n]*\n[\s\S]*?^" + indent + r"\}$", source, re.M)
    return match[0] if match else ""


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / "WalletHomeLoomLibrary.swift").read_text()
    support = (source / "WalletControllerSupport.swift").read_text()
    members = [
        "    func menu(", "    private static func currencyItem(", "    struct Record",
        "    static func transactionElementId(", "    private static func phaseName(", "    static func record(",
    ]
    subscriptions = [
        ("headerTitle", "subscribeTitle"), ("headerSubtitle", "subscribeSubtitle"),
        ("cardCollapsed", "subscribeCollapse"),
    ]
    members += ["    func " + method + "(" for _, method in subscriptions]
    members += ["    private func collapse(", "    private func updateHeader("]
    listener_code = [
        f'        let cancel{method} = {method} {{ values["walletHome.{name}", default: []].append($0) }}'
        for name, method in subscriptions if "    func " + method + "(" in swift
    ]
    cancellations = [f"        cancel{method}()" for _, method in subscriptions if "    func " + method + "(" in swift]
    properties = re.findall(
        r"^    private var (?:titleListeners|subtitleListeners|collapseListeners|nextListener|headerCollapsed|headerTitle|headerSubtitle)\b[^\n]+",
        swift, re.M,
    )
    output = destination / "WalletHomePresenter.swift"
    output.write_text("\n".join([
        "import LoomCore", wallet["currency_source"](repo),
        declaration((repo / behavior_path).read_text(), "func walletVisibleTransactions("),
        declaration(support, "enum WalletMainTab"), declaration(support, "enum WalletHomeBanner"),
        declaration(support, "func walletHomeBanners("), declaration(support, "func walletDisplayBalance("),
        declaration(swift, "func walletHomeHeaderBalanceText("),
        "final class WalletHomeLoomSession {", *properties,
        "    let walletContext: WalletContext", "    let state: WalletHomeState",
        "    init(walletContext: WalletContext, state: WalletHomeState) {",
        "        self.walletContext = walletContext", "        self.state = state", "    }",
        *(declaration(swift, name).replace("walletClassicAccent.lightness", "environment.accentLightness") for name in members),
        "    func headerUpdates(_ fractions: [CGFloat]) -> [String: [Value]] {",
        "        var values: [String: [Value]] = [:]", *listener_code,
        "        fractions.forEach(collapse)", *cancellations, "        return values", "    }", "}",
    ]))
    return [output, source / "Strings+WalletUI.swift"]
