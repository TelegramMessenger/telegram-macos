import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

enum StarGiftOriginalDetailsFooter {
    static let source = LoomScreenSource.bundled(id: "stars.gift.remove_original_details_footer", bundle: .module)

    static func footer(context: any AccountContextProtocol, details: Value) -> ModalAlertData.Footer? {
        guard let document = try? source.bundledDocument() else { return nil }
        let provider = context as? LoomUIContextProviding
        let measure = LoomRuntime(document: document, environment: provider?.loomUI.context.makeEnvironment(), libraries: .standard, trust: .app)
        let region = ModalAlertData.LoomRegion(
            source: source,
            state: ["info": details, "flat": .bool(theme.colors.listBackground == theme.colors.background)],
            height: { width in
                guard measure.handle("measure", [details, .int(Int(width))]) else { return 0 }
                return measure.value(of: "measuredHeight")?.asDouble ?? 0
            },
            account: context,
            images: provider?.loomImages
        )
        return ModalAlertData.Footer(id: "footer", loom: region)
    }
}
