import Cocoa
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

struct StarGiftNftSale: Equatable {
    let isLastSaleOnFragment: Bool
    let valueIsAverage: Bool
    let value: Int64
    let currency: String
    let initialSaleDate: Int32
    let initialSaleStars: Int64
    let initialSalePrice: Int64
    let lastSaleDate: Int32?
    let lastSalePrice: Int64?
    let floorPrice: Int64?
    let averagePrice: Int64?
    let listedCount: Int32?
    let fragmentListedCount: Int32?
    let fragmentListedUrl: String?
}

extension StarGiftNftSale {
    init(_ valueInfo: StarGift.UniqueGift.ValueInfo) {
        self.init(
            isLastSaleOnFragment: valueInfo.isLastSaleOnFragment,
            valueIsAverage: valueInfo.valueIsAverage,
            value: valueInfo.value,
            currency: valueInfo.currency,
            initialSaleDate: valueInfo.initialSaleDate,
            initialSaleStars: valueInfo.initialSaleStars,
            initialSalePrice: valueInfo.initialSalePrice,
            lastSaleDate: valueInfo.lastSaleDate,
            lastSalePrice: valueInfo.lastSalePrice,
            floorPrice: valueInfo.floorPrice,
            averagePrice: valueInfo.averagePrice,
            listedCount: valueInfo.listedCount,
            fragmentListedCount: valueInfo.fragmentListedCount,
            fragmentListedUrl: valueInfo.fragmentListedUrl
        )
    }
}

enum StarGiftNftValueLoomLibrary {
    static func make(context: any AccountContextProtocol, gift: StarGift.Gift, uniqueGift: StarGift.UniqueGift, valueInfo: StarGiftNftSale) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.starGiftNftValue])
        let imageSource = images(context: context, gift: gift)
        libraries.implementSource("starGiftNftValue.state") { _, call, update in
            if let origin = call.origin as? NSView, let screen = LoomScreenController.owner(of: origin) {
                screen.images = imageSource
                screen.stickerFiles.register(gift.file)
                if let model = uniqueGift.file {
                    screen.stickerFiles.register(model)
                }
            }
            update(record(gift: gift, uniqueGift: uniqueGift, valueInfo: valueInfo))
            return {}
        }
        libraries.implement("starGiftNftValue.labelWidth") { args in
            let widths = (args.first?.asList ?? []).map { label in
                let attributed = NSAttributedString.initialize(string: label.text, font: .normal(.text))
                return TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .leading)?.size.width ?? 0
            }
            return .double(Double(widths.max() ?? 0))
        }
        libraries.implement("starGiftNftValue.listingSpans") { args in
            listingSpans(text: args[0].text, url: args[1].text, sticker: args[2].text)
        }
        libraries.implementAction("starGiftNftValue.openMarketplace") { _, call in
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            if let marketplace = StarGift_MarketplaceController(context: context, peerId: context.peerId, gift: gift) {
                showModal(with: marketplace, for: window)
            }
        }
        return libraries
    }

    static func images(context: any AccountContextProtocol, gift: StarGift.Gift) -> LoomImageSource {
        let pipeline = LoomImagePipeline()
        let file = gift.file
        let name = LoomStickerFiles.name(file)
        pipeline.inlineMediaFactory = { id, size, _ in
            guard id == name else { return nil }
            return ListingSticker(file: file, context: context, size: size)
        }
        return pipeline
    }

    private static func record(gift: StarGift.Gift, uniqueGift: StarGift.UniqueGift, valueInfo: StarGiftNftSale) -> Value {
        func amount(_ amount: Int64) -> Value {
            .int(Int(amount))
        }

        return .record([
            "ready": .bool(true),
            "title": .string(uniqueGift.title),
            "number": .int(Int(uniqueGift.number)),
            "valueIsAverage": .bool(valueInfo.valueIsAverage),
            "isLastSaleOnFragment": .bool(valueInfo.isLastSaleOnFragment),
            "value": amount(valueInfo.value),
            "currency": .string(valueInfo.currency),
            "initialSaleDate": .string(stringForFullDate(timestamp: valueInfo.initialSaleDate)),
            "initialSaleStars": amount(valueInfo.initialSaleStars),
            "initialSalePrice": amount(valueInfo.initialSalePrice),
            "lastSaleDate": valueInfo.lastSaleDate.map { .string(stringForFullDate(timestamp: $0)) } ?? .null,
            "lastSalePrice": valueInfo.lastSalePrice.map(amount) ?? .null,
            "averagePrice": valueInfo.averagePrice.map(amount) ?? .null,
            "floorPrice": valueInfo.floorPrice.map(amount) ?? .null,
            "listedCount": valueInfo.listedCount.map { .int(Int($0)) } ?? .null,
            "fragmentListedCount": StarsHooks.shared.restrictGiftResaleToStars ? .null : valueInfo.fragmentListedCount.map { .int(Int($0)) } ?? .null,
            "fragmentListedUrl": StarsHooks.shared.restrictGiftResaleToStars ? .null : valueInfo.fragmentListedUrl.map(Value.string) ?? .null,
            "baseSticker": .string(LoomStickerFiles.name(gift.file)),
            "modelSticker": uniqueGift.file.map { .string(LoomStickerFiles.name($0)) } ?? .null,
        ])
    }

    private static func listingSpans(text: String, url: String, sticker: String) -> Value {
        func linked(_ text: String) -> Value {
            .record(["text": .string(text), "link": .string(url), "color": .string("accent")])
        }
        guard let placeholder = text.range(of: clown) else { return .list([linked(text)]) }
        return .list([
            linked(String(text[..<placeholder.lowerBound])),
            .record(["text": .string(clown), "emoji": .string(sticker), "link": .string(url), "size": .int(13)]),
            linked(String(text[placeholder.upperBound...])),
        ])
    }

    private final class ListingSticker: LoomInlineMedia {
        private let sticker: InlineStickerItemLayer
        private let context: any AccountContextProtocol

        var layer: CALayer { sticker }

        init(file: TelegramMediaFile, context: any AccountContextProtocol, size: CGSize) {
            self.context = context
            sticker = InlineStickerItemLayer(account: context.account, file: file, size: size)
            sticker.isPlayable = false
        }

        func setPlayable(_ playable: Bool) {
            sticker.isPlayable = playable && !context.isLite(.emoji)
        }

        func hosted(in view: NSView?) {
            sticker.superview = view
        }
    }
}
