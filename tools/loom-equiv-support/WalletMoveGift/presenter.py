def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / "WalletMoveGiftToWalletLoomLibrary.swift").read_text()
    host = (source / "WalletMoveGiftToWallet.swift").read_text()
    formatting = (source / "WalletFormat.swift").read_text()
    state = host[host.index("state: [") + len("state: "):host.index("],", host.index("state: [")) + 1]
    path = [line for line in host.splitlines() if "let path = " in line]
    output = destination / "WalletMoveGiftPresenter.swift"
    output.write_text("\n".join([
        "import AppKit\nimport LoomCore\nimport LoomTelegram",
        swift[swift.index("let walletMoveGiftPathSpacing"):swift.index("func walletMoveGiftEnvironment")],
        swift[swift.index("@available"):],
        formatting[formatting.index("public func walletAddressGroups("):formatting.index("public func walletAddressGrid(")],
        "@available(macOS 10.15, *)\npublic func moveGiftState(width: CGFloat, address: String) -> [String: Value] {",
        *path, "    return " + state, "}",
    ]))
    return [output, source / "Strings+WalletUI.swift"]
