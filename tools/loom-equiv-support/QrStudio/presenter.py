def between(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin + len(start))]


def fixture_sources(repo, source, files, destination):
    directory = source
    library = (directory / "QrStudioLoomLibrary.swift").read_text()
    code = (directory / "QrStudioCodePillLogic.swift").read_text()
    label = directory / "QrStudioPillLabel.swift"

    def section(start, end):
        return between(library, start, end)

    def record(items):
        closure = section(f"            let {items}Items:", "\n            }\n")
        return closure[closure.index("                return .record"):]

    actions = section("            switch action {\n            case .expire:\n                if wasFree",
                      "            switch action {\n            case .expire:\n                self.temporaryNoPaidToken")
    copy_link = section("        private func copyLink()", "        private func exportCardImage")
    copy_image = section("        private func copyImage()", "        private var isLookReady")
    pill = section("        private func publishPill()", "            self.pillPromise.set")
    fields = section('                "emojiPickerKey":', "            ]))").split("\n", 1)[1]
    state = section("            let giftItems:", "            let toastBaseColor").split("\n            }\n", 1)[1]

    parts = [
        "import AppKit\nimport LoomCore\nimport LoomUI",
        section("private func qrStudioHex(_ color: NSColor)", "private func qrStudioPaletteKey"),
        between(code, "enum QrStudioCodeAction:", "struct QrStudioShatter"),
        "enum QrStudioBurn {", between(code, "    static let refill:", "    static let dustRate:"),
        between(code, "    static func clock(", "    static func menu("), "}",
        "extension StudioFixture {",
        section("    private struct ToastBanner", "    private final class Session").replace("private struct", "struct", 1),
        section("        private func showToast(", "            self.publish(animated: true)"), "}",
        section("        private func presentNoPaidTokenError()", "        private func performCodeAction").replace("private func", "func"),
        "func codeToast(_ action: QrStudioCodeAction, wasFree: Bool) {", actions, "}",
        "func linkCopied() {", between(copy_link, "            self.showToast(", "\n"), "}",
        "func imageCopied() {", between(copy_image, '                self.showToast("image"', "\n"), "}",
        "func pill() -> Value { guard let price = paidPrice else { return .record([:]) }",
        between(pill, "            let time =", "            let inkLabel"),
        pill.split("label: inkLabel)\n", 1)[1].replace("self.pillEffects.scale", "scale"),
        "return .record(fields)\n}",
        section("        private func pillSpans(", "        private func registerUsername("),
        "func themeRecord(_ item: FixtureTheme, ring: String, isSelected: Bool) -> Value {", record("theme"), "}",
        "func paletteRecord(_ key: String, ring: String, isSelected: Bool) -> Value {", record("palette"), "}",
        """func presentation(username: String?, themeRows: [Value], paletteRows: [Value], giftRows: [Value],
                             loaded: Bool, giftCount: Int) -> [String: Value] {""",
        state,
        "let paidPrice = Int(self.paidPrice ?? 0)" if '"paidPrice":' in fields else "",
        "return [", fields.replace("self.areGiftsLoaded", "loaded").replace("self.look.gifts.count", "giftCount"), "]\n}\n}",
    ]
    destination.mkdir(exist_ok=True)
    presenter = destination / "StudioPresenter.swift"
    presenter.write_text("\n".join(parts))
    pill_label = destination / label.name
    pill_label.write_text(label.read_text().replace("import TGUIKit\n", ""))
    return [presenter, pill_label, directory / "Strings+QrStudioUI.swift"]
