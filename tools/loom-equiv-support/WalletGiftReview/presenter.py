def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / "WalletGiftReviewLoomLibrary.swift").read_text()
    start = swift.index("    var state:", swift.index("func walletGiftReviewState("))
    end = swift.index("    if !review.rows.isEmpty", start)
    output = destination / "WalletGiftReviewPresenter.swift"
    output.write_text("import LoomCore\n" +
                      "public func giftReviewState(compact: Bool, summary: String, ok: String) -> [String: Value] {\n" +
                      "    let review = (summary: summary, confirmationTitle: ok)\n" +
                      swift[start:end].replace("theme.colors.isDark", "false") + "    return state\n}\n")
    return [output, source / "Strings+WalletUI.swift"]
