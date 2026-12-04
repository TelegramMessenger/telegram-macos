import AppKit
import InlineStickerLayer
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum Star_AuctionPreviewLoomLibrary {
    struct Auction: Equatable {
        let gift: StarGift
        let state: GiftAuctionContext.State.AuctionState
        let acquiredCount: Int32
    }

    struct Capabilities {
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
        let onResult: (Value) -> Void
    }

    static func make(context: any AccountContextProtocol, auctionContext: GiftAuctionContext, callback: @escaping () -> Void) -> Capabilities {
        let gift = auctionContext.gift
        let auction: Signal<Auction?, NoError> = auctionContext.state |> map { $0.map { Auction(gift: $0.gift, state: $0.auctionState, acquiredCount: $0.myState.acquiredCount) } }
        let libraries = LoomLibraries([LoomTelegramLibraries.StarAuctionPreview])
        let images = AuctionImages(context: context)
        let generic = gift.generic
        let link = context.meUrlPrefix + "auction/\(generic?.auctionSlug ?? "")"
        var latest: Auction?
        let acquiredRequest = MetaDisposable()

        libraries.implementSource("StarAuctionPreview.state") { _, call, update in
            var previous: Value?
            let publish = {
                let value = record(gift: generic, auction: latest, timeDifference: context.timeDifference)
                if value != previous {
                    previous = value
                    update(value)
                }
            }

            let subscription = (auction |> deliverOnMainQueue).startStrict(next: { current in
                latest = current
                images.footerFile = current?.gift.generic?.file
                publish()
            })
            let appearance = (appearanceSignal |> deliverOnMainQueue).startStrict(next: { _ in
                publish()
            })
            publish()
            return {
                subscription.dispose()
                appearance.dispose()
                acquiredRequest.set(nil)
            }
        }
        libraries.implement("StarAuctionPreview.countdown") { args in
            .string(formatDHm(from: Int32(clamping: args.first?.asInt ?? 0)))
        }
        libraries.implement("StarAuctionPreview.tableLayout") { args in
            tableLayout(width: CGFloat(args[0].asDouble ?? 340), rows: args[1].asList ?? [])
        }
        libraries.implementAction("StarAuctionPreview.openAbout") { _, call in
            if let generic, let modal = Star_AuctionInfoController(context: context, gift: generic) {
                showModal(with: modal, for: window(for: call, context: context))
            }
        }
        libraries.implementAction("StarAuctionPreview.openLearn") { _, call in
            if let modal = StarGift_LearnAboutGifts(context: context) {
                showModal(with: modal, for: window(for: call, context: context))
            }
        }
        libraries.implementAction("StarAuctionPreview.share") { _, call in
            AppActions.perform(.starsShareLink, context, (link, window(for: call, context: context)))
        }
        libraries.implementAction("StarAuctionPreview.copyLink") { _, _ in
            copyToClipboard(link)
        }
        libraries.implementAction("StarAuctionPreview.openAcquired") { _, call in
            guard let gift = latest?.gift.generic else { return }
            let window = window(for: call, context: context)
            let signal = context.engine.payments.getGiftAuctionAcquiredGifts(giftId: gift.id) |> deliverOnMainQueue
            acquiredRequest.set(showModalProgress(signal: signal, for: window).start(next: { gifts in
                if let modal = Star_AuctionAcquiredController(context: context, gift: gift, gifts: gifts) { showModal(with: modal, for: window) }
            }))
        }
        libraries.implementAction("StarAuctionPreview.openVariants") { _, call in
            if let gift = latest?.gift {
                if let modal = StarGift_ModelBuilderController(context: context, gift: gift, giftId: gift.giftId) {
                    showModal(with: modal, for: window(for: call, context: context))
                }
            }
        }

        let artwork = generic.map { StarAuctionInfoLoomLibrary.make(context: context, gift: $0).layers }
        let layers: LoomHostedLayerFactory = { element in artwork?(element) }
        return Capabilities(libraries: libraries, layers: layers, images: images, onResult: { result in
            if result.asString == "join" { callback() }
        })
    }

    private static func record(gift: StarGift.Gift?, auction: Auction?, timeDifference: TimeInterval) -> Value {
        guard let gift else { return .record(["ready": .bool(true), "hasGift": .bool(false)]) }
        let title = gift.title ?? L.star.auctionPreviewAuction
        let dates: (start: Int32, end: Int32)?
        var currentRound: Int32 = 0
        var totalRounds: Int32 = 0
        var rounds: [GiftAuctionContext.State.Round] = []
        var averagePrice: Int64 = 0
        var finished = false
        switch auction?.state {
        case let .ongoing(_, start, end, _, _, _, _, _, current, total, schedule, _):
            dates = (start, end)
            currentRound = current
            totalRounds = total
            rounds = schedule
        case let .finished(start, end, average, _, _, _):
            dates = (start, end)
            averagePrice = average
            finished = true
        case nil:
            dates = nil
        }

        let hasDetails = dates != nil && gift.auctionGiftsPerRound != nil
        let dropSize = Int(gift.auctionGiftsPerRound ?? 0)
        let linked = auction?.gift.generic
        let footerFile = linked.map { "auctionGift.\($0.file.fileId.id)" }
        let acquired = auction?.acquiredCount ?? 0
        let more = "[\(L.star.auctionPreviewLearnMoreAboutGifts)](learn)"
        let bidders = L.star.auctionPreviewBidders(dropSize)
        let availability: Value = gift.availability.map {
            .record(["remains": .int(Int($0.remains)), "total": .int(Int($0.total))])
        } ?? .null

        return .record([
            "ready": .bool(true),
            "hasGift": .bool(true),
            "title": .string(title),
            "backdrop": backdrop(gift.background),
            "intro": spans(L.star.auctionPreviewLearnMore(bidders, title), color: "white@0.8", chevron: "auctionChevronWhite"),
            "introMore": spans(more, color: "white@0.8", chevron: "auctionChevronWhite"),
            "hasDetails": .bool(hasDetails),
            "finished": .bool(finished),
            "startDate": .int(Int(dates?.start ?? 0)),
            "endDate": .int(Int(dates?.end ?? 0)),
            "auctionStart": .int(Int(gift.auctionStartDate ?? 0)),
            "timeDifference": .double(timeDifference),
            "start": .string(dates.map { stringForFullDate(timestamp: $0.start) } ?? ""),
            "end": .string(dates.map { stringForFullDate(timestamp: $0.end) } ?? ""),
            "dropSize": .int(dropSize),
            "currentRound": .int(Int(currentRound)),
            "totalRounds": .int(Int(totalRounds)),
            "rounds": .list(roundRecords(rounds, total: totalRounds)),
            "averagePrice": .int(Int(averagePrice)),
            "availability": availability,
            "acquired": acquired > 0 && footerFile != nil ? spans("[\(clown_space)\(L.star.auctionItemsBought(Int(acquired))) >](acquired)", color: "accent", gift: footerFile) : .null,
            "variants": spansForVariants(linked?.upgradeVariantsCount, gift: footerFile),
        ])
    }

    private static func backdrop(_ background: StarGift.Gift.Background?) -> Value {
        guard let background else { return .null }
        return .list([background.centerColor, background.edgeColor].map {
            .string(String(format: "#%06x", theme.contentFilter.apply(rgb: UInt32(bitPattern: $0) & 0xffffff)))
        })
    }

    private static func roundRecords(_ rounds: [GiftAuctionContext.State.Round], total: Int32) -> [Value] {
        rounds.enumerated().map { index, round in
            let from = Int(round.num)
            let to = index + 1 < rounds.count ? Int(rounds[index + 1].num) - 1 : Int(total)
            let duration = autoremoveLocalized(Int(round.duration))
            let value: String
            switch round {
            case .generic:
                value = from == to ? duration : L.star.auctionPreviewDurationEach(duration)
            case let .extendable(_, _, top, window):
                value = L.star.auctionPreviewDurationExtendable(duration, autoremoveLocalized(Int(window)), "\(top)")
            }
            return .record(["id": .int(index), "from": .int(from), "to": .int(to), "duration": .string(value)])
        }
    }

    private static func spansForVariants(_ variants: Int32?, gift: String?) -> Value {
        guard let variants, let gift else { return .null }
        let label = L.star.auctionPreviewViewVariants("\(clown_space)\(variants.formattedWithSeparator)")
        return spans("[\(label)](variants)", color: "accent", gift: gift, chevron: "auctionChevronAccent")
    }

    private static func spans(_ markdown: String, color: String, gift: String? = nil, chevron: String? = nil) -> Value {
        let medium = NSFont.medium(.text)
        let emphasis = MarkdownAttributeSet(font: medium, textColor: .white)
        let attributes = MarkdownAttributes(
            body: MarkdownAttributeSet(font: .normal(.text), textColor: .white),
            bold: emphasis,
            link: emphasis,
            linkAttribute: { (NSAttributedString.Key.link.rawValue, $0.isEmpty ? "about" : $0) }
        )
        let text = parseMarkdownIntoAttributedString(markdown, attributes: attributes)
        var parts: [Value] = []
        var hasChevron = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let string = (text.string as NSString).substring(with: range)
            var style: [String: Value] = ["color": .string(color)]
            if attributes[.font] as? NSFont == medium { style["weight"] = .string("medium") }
            if let link = attributes[.link] as? String { style["link"] = .string(link) }
            var plain = ""
            for character in string {
                let media: String?
                if String(character) == clown, let gift {
                    media = gift
                } else if character == ">", let chevron, !hasChevron {
                    media = chevron
                    hasChevron = true
                } else {
                    media = nil
                }
                if let media {
                    if !plain.isEmpty {
                        parts.append(.record(style.merging(["text": .string(plain)]) { _, value in value }))
                        plain = ""
                    }
                    parts.append(.record(style.merging(["text": .string(clown), "emoji": .string(media)]) { _, value in value }))
                } else {
                    plain.append(character)
                }
            }
            if !plain.isEmpty {
                parts.append(.record(style.merging(["text": .string(plain)]) { _, value in value }))
            }
        }
        return .list(parts)
    }

    private static func tableLayout(width: CGFloat, rows: [Value]) -> Value {
        let records = rows.compactMap { value -> LoomRecord? in
            guard case let .record(record) = value else { return nil }
            return record
        }
        let labels = records.map { row in measure(row["label"]?.text ?? "", width: width / 1.5 - 40) }
        let left = (labels.map(\.width).max() ?? 0) + 20
        let heights = zip(records, labels).map { row, label in
            let star: CGFloat = row["star"]?.isTruthy == true ? 25 : 0
            let value = measure(row["value"]?.text ?? "", width: width - 60 - left - star)
            return Value.double(Double(label.height + 8 + value.height))
        }
        return .record(["left": .double(Double(left)), "heights": .list(heights), "hairline": .double(Double(CGFloat.borderSize))])
    }

    private static func measure(_ text: String, width: CGFloat) -> CGSize {
        let attributedText = NSAttributedString.initialize(string: text, font: .normal(.text))
        return TextSystem.shapeAttributedText(attributedText, maxWidth: max(1, width), alignment: .leading)?.size ?? .zero
    }

    private static func window(for call: LoomCall, context: any AccountContextProtocol) -> Window {
        ((call.origin as? NSView)?.window as? Window) ?? context.window
    }
}

private final class AuctionImages: LoomImageSource {
    private weak var context: (any AccountContextProtocol)?
    var footerFile: TelegramMediaFile?

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func handles(_ name: String) -> Bool {
        name == "auctionPreview:star" || name == "auctionPreview:more"
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let icon = name == "auctionPreview:star"
            ? TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(scale: scale)
            : TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(.white, scale: scale)
        update(icon, false)
        return nil
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        if id == "auctionChevronWhite" || id == "auctionChevronAccent" {
            let color: NSColor = id == "auctionChevronWhite" ? .white.withAlphaComponent(0.8) : theme.colors.accent
            let image = NSImage(named: "Icon_GeneralNext")?.precomposed(color)
            return AuctionInlineMedia(image: image)
        }

        guard let context, let file = footerFile, id == "auctionGift.\(file.fileId.id)" else { return nil }
        return AuctionInlineMedia(file: file, size: size, context: context)
    }
}

private final class AuctionInlineMedia: LoomInlineMedia {
    let layer: CALayer
    private weak var context: (any AccountContextProtocol)?

    init(image: CGImage?) {
        layer = CALayer()
        layer.contents = image
        layer.contentsGravity = .center
        layer.contentsScale = System.backingScale
    }

    init(file: TelegramMediaFile, size: CGSize, context: any AccountContextProtocol) {
        self.context = context
        let sticker = InlineStickerItemLayer(account: context.account, file: file, size: size)
        sticker.isPlayable = false
        layer = sticker
    }

    func setPlayable(_ playable: Bool) {
        (layer as? InlineStickerItemLayer)?.isPlayable = playable && context?.isLite(.emoji) == false
    }

    func hosted(in view: NSView?) {
        (layer as? InlineStickerItemLayer)?.superview = view
    }
}
