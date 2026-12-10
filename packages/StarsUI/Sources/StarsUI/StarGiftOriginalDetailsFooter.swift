import ModalAlerts
import AppKit
import InputDataUI
import InputTextView
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramTheme

enum StarGiftOriginalDetailsFooter {
    static let documentId = "stars.gift.remove_original_details_footer"

    static func footer(
        context: any AccountContextProtocol,
        text: NSAttributedString,
        source: LoomScreenSource = .bundled(id: documentId, bundle: .module)
    ) -> ModalAlertData.Footer? {
        let model = Model(text: text)
        guard model.isSupported else { return nil }
        let libraries = LoomLibraries([LoomTelegramLibraries.starGiftNft])
        libraries.implement("starGiftNft.originalDetails") { args in
            model.layout(width: args.first?.asDouble.map { CGFloat($0) } ?? 340)
        }
        let images = GiftLoomImages(
            owner: model,
            fallback: (context as? LoomUIContextProviding)?.loomImages,
            handles: { _, _ in false },
            load: { _, _, _, _ in nil },
            inlineMedia: { $0.messageText.makeInlineMedia($1, size: $2, context: context) }
        )
        let region = ModalAlertData.LoomRegion(
            source: source,
            height: { model.height(width: $0) },
            account: context,
            libraries: libraries,
            images: images,
            hostText: model.registry
        )
        return ModalAlertData.Footer(id: "footer", loom: region)
    }

    final class Model {
        private static let horizontalInset: CGFloat = 20
        private static let maximumWidth: CGFloat = 600
        private static let textInset: CGFloat = 14
        private static let verticalInset: CGFloat = 12

        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        private(set) lazy var messageText = GiftMessageLoomText(registry: registry)
        private let text: NSAttributedString
        private let content: LoomCaptionContent

        init(text: NSAttributedString) {
            self.text = text
            content = LoomCaptionContent(text)
        }

        var isSupported: Bool {
            let shape = content.measure(width: 300, lineLimit: nil)
            return LoomCaptionSurface(content: content, shape: shape, presentation: .init()).hosted != nil
        }

        private func cardWidth(for width: CGFloat) -> CGFloat {
            min(Self.maximumWidth, width - Self.horizontalInset * 2)
        }

        private func textWidth(for width: CGFloat) -> CGFloat {
            max(1, cardWidth(for: width) - Self.textInset * 2)
        }

        func height(width: CGFloat) -> CGFloat {
            content.measure(width: textWidth(for: CGFloat(Int(width))), lineLimit: nil).size.height + Self.verticalInset * 2
        }

        func layout(width proposed: CGFloat) -> Value {
            let width = CGFloat(Int(proposed))
            let layout = messageText.layout(text, width: textWidth(for: width), minimumHeight: 0)
            let cardHeight = layout.size.height + Self.verticalInset * 2
            let colors = theme.colors
            let radius: CGFloat = colors.listBackground == colors.background ? 0 : min(20, cardHeight / 2)
            var fields = layout.fields
            fields["cardWidth"] = .double(Double(cardWidth(for: width)))
            fields["cardHeight"] = .double(Double(cardHeight))
            fields["radius"] = .double(Double(radius))
            return .record(fields)
        }
    }
}
