extra_paths = ["packages/StarsUI/Sources/StarsUI/GiftingLoomLibrary.swift"]

factories = {"stars.gift.transfer.confirm": "transferConfirmExamples", "stars.gifting.confirm": "giftingConfirmExamples"}


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    fields = code[code.index("    static let stickerKey"):code.index("    static func make(")]
    presenter = code[code.index("    static func header("):code.index("    private static func measure(")]
    fixture = "import AppKit\nimport LoomCore\nenum GiftTransferConfirmLoomLibrary {\n" + fields + presenter + """
    private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).size
    }
}
"""
    gifting = (repo / extra_paths[0]).read_text()
    state = gifting[gifting.index("            var state: [String: Value]"):gifting.index("            state.merge(giftingConfirmationFooter")]
    cancel = [line for line in state.splitlines() if '"cancelTitle":' in line]
    if cancel:
        cancel_value = gifting.split("            let cancel = ", 1)[1].splitlines()[0]
        fixture += "func giftingCancelState() -> [String: Value] {\n    let cancel = " + cancel_value + "\n    return [\n" + cancel[0] + "\n    ]\n}\n"
    else:
        fixture += "func giftingCancelState() -> [String: Value] { [:] }\n"
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture)
    return [result, source / "Strings+StarsUI.swift"]
