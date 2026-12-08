def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    content = (source / "WalletRecipientInfoLoomLibrary.swift").read_text()
    start = content.index("\n}", content.index("func walletRecipientInfoEnvironment(")) + 2
    formatting = (source / "WalletFormat.swift").read_text()
    output = destination / "WalletRecipientInfoPresenter.swift"
    output.write_text("\n".join([
        "import LoomCore",
        content[start:content.index("func walletRecipientInfoMeta(")],
        formatting[formatting.index("public func walletAddressGroups("):formatting.index("public func walletAddressGrid(")],
    ]))
    return [output, source / "Strings+WalletUI.swift"]
