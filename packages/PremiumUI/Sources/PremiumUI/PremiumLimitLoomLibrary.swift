import Cocoa
import AppAnalytics
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import LocalAnimations
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

enum PremiumLimitLoomLibrary {
    static func make(context: any AccountContextProtocol, type: PremiumLimitController.LimitType, analyticsContext: AnalyticsContext?, counts fixture: Signal<PremiumLimitController.Counts, NoError>? = nil) -> LoomLibraries {
        let images = PremiumLimitImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let libraries = LoomLibraries([LoomTelegramLibraries.premiumLimit])
        libraries.implementSource("premiumLimit.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            let counts = fixture ?? self.counts(context: context, type: type)
            let disposable = (combineLatest(counts, appearanceSignal) |> deliverOnMainQueue).start(next: { counts, _ in
                update(record(context: context, type: type, counts: counts, images: images))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("premiumLimit.upgrade") { _, _ in
            guard !context.premiumIsBlocked else { return }
            let controller = PremiumBoardingController(context: context, source: type.eventSource, analyticsContext: analyticsContext ?? Analytics.shared.unresolvedContext())
            prem(with: controller, for: context.window)
        }
        return libraries
    }

    private static func counts(context: any AccountContextProtocol, type: PremiumLimitController.LimitType) -> Signal<PremiumLimitController.Counts, NoError> {
        let pinnedCount: Signal<Int?, NoError> = context.account.postbox.transaction { transaction in
            switch type {
            case .pin:
                return transaction.getPinnedItemIds(groupId: .root).count
            case .pinInArchive:
                return transaction.getPinnedItemIds(groupId: Namespaces.PeerGroup.archive).count
            case let .pinInFolders(groupId):
                return transaction.getPinnedItemIds(groupId: groupId).count
            default:
                return nil
            }
        }
        let foldersCount: Signal<Int, NoError> = context.engine.peers.updatedChatListFilters() |> take(1) |> map { $0.count }
        let savedStickersCount: Signal<Int, NoError> = context.account.postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudSavedStickers], namespaces: [Namespaces.ItemCollection.CloudStickerPacks], aroundIndex: nil, count: 100) |> take(1) |> map {
            $0.orderedItemListsViews[0].items.count
        }
        let savedGifsCount: Signal<Int, NoError> = context.account.postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudRecentGifs], namespaces: [Namespaces.ItemCollection.CloudStickerPacks], aroundIndex: nil, count: 100) |> take(1) |> map {
            $0.orderedItemListsViews[0].items.count
        }
        let publicLinksCount: Signal<Int?, NoError> = .single(nil) |> then(context.engine.peers.channelAddressNameAssignmentAvailability(peerId: nil) |> mapToSignal { result -> Signal<Int?, NoError> in
            if case .addressNameLimitReached = result {
                return combineLatest(context.engine.peers.adminedPublicChannels(), HiddenChatsContext.context(for: context.account).visibility)
                    |> map { channels, visibility in Optional(channels.filter { visibility.isVisible($0.peer.id) }.count) }
            } else {
                return .single(0)
            }
        })
        return combineLatest(pinnedCount, foldersCount, savedGifsCount, savedStickersCount, publicLinksCount)
            |> map { pinnedCount, foldersCount, savedGifsCount, savedStickersCount, publicLinksCount in
                PremiumLimitController.Counts(pinnedCount: pinnedCount, foldersCount: foldersCount, savedGifsCount: savedGifsCount, savedStickersCount: savedStickersCount, publicLinksCount: publicLinksCount)
            }
    }

    fileprivate static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        let attributedText = NSAttributedString.initialize(string: text, color: .white, font: font)
        return TextSystem.shapeAttributedText(attributedText, maxWidth: .greatestFiniteMagnitude, alignment: .leading)?.size.width ?? 0
    }

    private static func record(context: any AccountContextProtocol, type: PremiumLimitController.LimitType, counts: PremiumLimitController.Counts, images: PremiumLimitImages) -> Value {
        let limits = context.premiumLimits
        let blocked = context.premiumIsBlocked
        let badge = images.badge(text: type.defaultLimit(limits, counts: counts), icon: type.icon, premium: !blocked)
        let lottie: LocalAnimatedSticker
        if case .accounts = type {
            lottie = .premium_addone
        } else {
            lottie = .premium_double
        }
        let free = type.defaultLimit(limits)
        let premium = type.premiumLimit(limits)
        return .record([
            "ready": .bool(true),
            "blocked": .bool(blocked),
            "kind": .string(type.subsource.rawValue),
            "locked": .bool(limits.premium_purchase_blocked),
            "percent": .double(Double(max(0, min(1, type.percent(limits, counts: counts))))),
            "free": .string(free),
            "premium": .string(premium),
            "badge": .string(badge.name),
            "badgeWidth": .double(Double(badge.size.width)),
            "badgeHeight": .double(Double(badge.size.height)),
            "acceptWidth": .double(Double(textWidth(L.premium.limitIncrease, font: .medium(.text)) + 10 + 24 + 100)),
            "lottie": .string("lottie:\(lottie.rawValue):tint"),
        ])
    }
}

private final class PremiumLimitImages: LoomImageSource {
    private struct Badge {
        let text: String
        let icon: CGImage
        let premium: Bool
        let size: NSSize
    }

    private let fallback: LoomImageSource?
    private var badges: [String: Badge] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func badge(text: String, icon: CGImage, premium: Bool) -> (name: String, size: NSSize) {
        let textWidth = PremiumLimitLoomLibrary.textWidth(text, font: .avatar(20))
        let size = NSMakeSize(textWidth + 10 + icon.backingSize.width + 40, premium ? 50 : 40)
        let ink = premium ? "premium" : PremiumLimitHex.hex(theme.colors.accent)
        let name = "premiumLimit:badge:\(text):\(icon.hashValue):\(ink)"
        badges[name] = Badge(text: text, icon: icon, premium: premium, size: size)
        return (name, size)
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("premiumLimit:") || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("premiumLimit:") && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("premiumLimit:") else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        guard let badge = badges[name] else {
            update(nil, false)
            return nil
        }
        update(Self.draw(badge), false)
        return nil
    }

    private static func draw(_ badge: Badge) -> CGImage? {
        let size = badge.size
        let pill = generateImage(NSMakeSize(size.width, badge.premium ? size.height - 10 : size.height), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            let path = CGMutablePath()
            path.addRoundedRect(in: NSMakeRect(0, 0, size.width, size.height), cornerWidth: size.height / 2, cornerHeight: size.height / 2)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
        })!
        let corner = generateImage(NSMakeSize(30, 10), contextGenerator: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(NSColor.black.cgColor)
            context.scaleBy(x: 0.333, y: 0.333)
            let _ = try? drawSvgPath(context, path: "M85.882251,0 C79.5170552,0 73.4125613,2.52817247 68.9116882,7.02834833 L51.4264069,24.5109211 C46.7401154,29.1964866 39.1421356,29.1964866 34.4558441,24.5109211 L16.9705627,7.02834833 C12.4696897,2.52817247 6.36519576,0 0,0 L85.882251,0 ")
            context.fillPath()
        })!
        let clip = generateImage(size, rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            ctx.draw(pill, in: NSMakeRect(0, 0, pill.backingSize.width, pill.backingSize.height))
            ctx.draw(corner, in: NSMakeRect(size.bounds.focus(corner.backingSize).minX, pill.backingSize.height, corner.backingSize.width, corner.backingSize.height))
        })!
        let background = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            if !badge.premium {
                ctx.clip(to: size.bounds, mask: pill)
                ctx.setFillColor(theme.colors.accent.cgColor)
                ctx.fill(size.bounds)
            } else {
                ctx.clip(to: size.bounds, mask: clip)
                let gradient = CGGradient.evenlySpaced(premiumGradient.compactMap { $0.cgColor }, colorSpace: deviceColorSpace)!
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: size.height), options: CGGradientDrawingOptions())
            }
        })!
        let text = TextNode.layoutText(maybeNode: nil, .initialize(string: badge.text, color: .white, font: .avatar(20)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
        let iconSize = badge.icon.backingSize
        let containerWidth = text.0.size.width + 10 + iconSize.width
        let containerX = floorToScreenPixels(System.backingScale, (size.width - containerWidth) / 2)
        return generateImage(size, rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(background, in: size.bounds)
            ctx.restoreGState()
            let iconY = floorToScreenPixels(System.backingScale, (40 - iconSize.height) / 2)
            ctx.saveGState()
            ctx.translateBy(x: containerX, y: iconY + iconSize.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(badge.icon, in: NSMakeRect(0, 0, iconSize.width, iconSize.height))
            ctx.restoreGState()
            let textY = floorToScreenPixels(System.backingScale, (40 - text.0.size.height) / 2)
            text.1.draw(NSMakeRect(containerX + iconSize.width + 10, textY, text.0.size.width, text.0.size.height), in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .clear)
        })
    }
}

private enum PremiumLimitHex {
    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func b(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return String(format: "%08x", b(c.redComponent) << 24 | b(c.greenComponent) << 16 | b(c.blueComponent) << 8 | b(c.alphaComponent))
    }
}
