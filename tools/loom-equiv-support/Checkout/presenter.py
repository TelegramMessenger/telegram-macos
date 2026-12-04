def between(source, start, end):
    offset = source.index(start)
    return source[offset:source.index(end, offset)]


def fixture_sources(repo, source, files, destination):
    presenter = source / files[0]
    model = repo / "submodules/telegram-ios/submodules/TelegramCore/Sources/TelegramEngine/Payments/BotPaymentForm.swift"
    geometry = repo / "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift"
    source = presenter.read_text()
    core = model.read_text()
    appkit = geometry.read_text()
    sections = [
        "import AppKit\nimport LoomCore\nimport LoomTelegram\nimport LoomUI",
        between(core, "public struct BotPaymentInvoiceFields", "public struct BotPaymentNativeProvider"),
        between(core, "public struct BotPaymentShippingAddress", "public enum BotPaymentSavedCredentials"),
        between(core, "public struct BotPaymentShippingOption", "extension BotPaymentShippingOption"),
        between(core, "public enum SendBotPaymentFormError", "public enum SendBotPaymentResult"),
        "extension CGSize {",
        between(appkit, "    func aspectFitted(", "    func multipliedByScreenScale"),
        "}\nextension NSAttributedString {",
        between(appkit, "    convenience init(string: String, font:", "\n\n\n}"),
        "}\nenum PaymentsCheckoutLoomLibrary {",
        between(source, "    static func presentationLibraries(", "    static func preview("),
        "    static func previewState(invoice: FixtureInvoice) -> [String: Value] {",
        between(source, "        var state:", "            let account = context.account"),
        between(source, "            let key =", "            images.update("),
        between(source, '            state["photo"]', "        return (state, images)"),
        "        return state\n    }\n}\nfinal class Checkout {",
        between(source, "        var form: BotPaymentForm?", "        var credentials:"),
        between(source, "        private func publish()", "        func editInfo(").replace("private func publish", "func publish"),
        "var credentials: Value?",
        between(source, "        private func setMethod(", "        func saveMethod(").replace("private func", "func"),
        "func offerSave(event: String, form: BotPaymentForm, call: LoomCall) {",
        between(source, "                    self.setMethod(.webToken(.init(title: token.title", "                }) else").split("\n", 1)[1],
        "}",
        source[source.index("        private static func paymentError("):].replace("private static func", "static func").rsplit("}", 1)[0],
    ]
    destination.mkdir(exist_ok=True)
    result = destination / presenter.name
    result.write_text("\n".join(sections))
    return [result]
