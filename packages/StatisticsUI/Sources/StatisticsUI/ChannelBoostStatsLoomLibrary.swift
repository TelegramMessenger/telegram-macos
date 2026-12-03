import Cocoa
import BoostUI
import Colors
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramIconsTheme
import TelegramTheme
import TelegramUtils

struct ChannelBoostStatsBooster: Equatable {
    typealias Flags = ChannelBoostersContext.State.Boost.Flags

    let flags: Flags
    let id: String
    let peer: EnginePeer?
    let date: Int32
    let expires: Int32
    let multiplier: Int32
    let stars: Int64?
    let slug: String?
}

struct ChannelBoostStatsPrepaid: Equatable {
    let id: Int64
    let prize: PrepaidGiveaway.Prize
    let quantity: Int32
}

enum ChannelBoostStatsLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, isGroup: Bool) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelBoostStats])
        let images = makeImages(context: context)
        let boosters = ChannelBoostersContext(account: context.account, peerId: peerId, gift: false)
        var latestPeer: Peer?
        var latestStatus: ChannelBoostStatus?
        var latestMyStatus: MyBoostStatus?
        var latestBoosters: ChannelBoostersContext.State?

        libraries.implementSource("channelBoostStats.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
                screen.layers = BoostStatsTrackLayer.make
                screen.set("hostedBoostTrack", .bool(true))
                screen.set("isGroup", .bool(isGroup))
            }
            let status = context.engine.peers.getChannelBoostStatus(peerId: peerId)
            let myStatus = context.engine.peers.getMyBoostStatus()
            let peer = context.account.postbox.loadedPeerWithId(peerId)
            let disposable = (combineLatest(peer, status, boosters.state, myStatus) |> deliverOnMainQueue).start(next: { peer, status, state, myStatus in
                latestPeer = peer
                latestStatus = status
                latestMyStatus = myStatus
                latestBoosters = state
                let people = state.boosts.map {
                    ChannelBoostStatsBooster(flags: $0.flags, id: $0.id, peer: $0.peer, date: $0.date, expires: $0.expires, multiplier: $0.multiplier, stars: $0.stars, slug: $0.slug)
                }
                let prepaid = (status?.prepaidGiveaways ?? []).map {
                    ChannelBoostStatsPrepaid(id: $0.id, prize: $0.prize, quantity: $0.quantity)
                }
                images.update(people.compactMap { $0.peer?._asPeer() })
                update(record(
                    status: status, link: link(context: context, peer: peer), prepaid: prepaid,
                    boosters: people, count: state.count, loadingMore: state.isLoadingMore,
                    canLoadMore: state.canLoadMore,
                    giftsAvailable: context.appConfiguration.getBoolValue("giveaway_gifts_purchase_available", orElse: false)
                ))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("channelBoostStats.showMore") { _, _ in
            guard let state = latestBoosters, state.canLoadMore, !state.isLoadingMore else { return }
            boosters.loadMore()
        }
        libraries.implementAction("channelBoostStats.giveaway") { args, _ in
            let prepaid: PrepaidGiveaway?
            if let id = args.first?.asString {
                guard let prize = latestStatus?.prepaidGiveaways.first(where: { String($0.id) == id }) else { return }
                prepaid = prize
            } else {
                prepaid = nil
            }
            if let giveaway = GiveawayModalController(context: context, peerId: peerId, prepaid: prepaid, isGroup: isGroup) {
                showModal(with: giveaway, for: context.window)
            }
        }
        libraries.implementAction("channelBoostStats.boost") { args, _ in
            guard let peer = latestPeer, let status = latestStatus else { return }
            if let boost = BoostChannelModalController(context: context, peer: peer, boosts: status, myStatus: latestMyStatus, onlyFeatures: args.first?.isTruthy == true) {
                showModal(with: boost, for: context.window)
            }
        }
        libraries.implementAction("channelBoostStats.openProfile") { args, _ in
            guard let id = args.first?.asString.flatMap(Int64.init),
                  let peer = latestBoosters?.boosts.first(where: { $0.peer?.id.toInt64() == id })?.peer else { return }
            AppActions.perform(.statisticsOpenPeerInfo, context, (peer.id, nil))
        }
        libraries.implementAction("channelBoostStats.openGift") { args, _ in
            guard let slug = args.first?.asString, !slug.isEmpty,
                  latestBoosters?.boosts.contains(where: { $0.slug == slug }) == true else { return }
            AppActions.perform(.statisticsOpenGiftSlug, context, slug)
        }
        libraries.implementAction("channelBoostStats.copyLink") { _, _ in
            guard let peer = latestPeer else { return }
            copyToClipboard(link(context: context, peer: peer))
        }
        libraries.implementAction("channelBoostStats.shareLink") { _, _ in
            guard let peer = latestPeer else { return }
            AppActions.perform(.statisticsShareLink, context, link(context: context, peer: peer))
        }
        return libraries
    }

    static func makeImages(context: any AccountContextProtocol) -> LoomPeerAvatars {
        LoomPeerAvatars(account: context.account, fallback: ChannelBoostStatsImages(), placeholderFont: { _ in .avatar(13) })
    }

    static func link(context: any AccountContextProtocol, peer: Peer) -> String {
        let address = peer.addressName ?? "c/\(peer.id.id._internalGetInt64Value())"
        return context.meUrlPrefix + address + "?boost"
    }

    static func record(
        status: ChannelBoostStatus?, link: String, prepaid: [ChannelBoostStatsPrepaid],
        boosters: [ChannelBoostStatsBooster], count: Int32?, loadingMore: Bool,
        canLoadMore: Bool, giftsAvailable: Bool
    ) -> Value {
        let progress: Value
        if let status {
            let level = NSAttributedString.initialize(string: L.boost.badgeLevel(status.level), font: .medium(13))
            let levelLabelWidth = TextSystem.shapeAttributedText(level, maxWidth: .greatestFiniteMagnitude, alignment: .natural)?.size.width ?? 0
            progress = .record([
                "level": .int(status.level),
                "boosts": .int(status.boosts),
                "current": .int(status.currentLevelBoosts),
                "next": status.nextLevelBoosts.map(Value.int) ?? .null,
                "counterWidth": .double(Double(BoostLoomLibrary.counterBadgeWidth(String(status.boosts)))),
                "levelLabelWidth": .double(Double(levelLabelWidth)),
                "premiumCount": .int(Int(status.premiumAudience?.value ?? 0)),
                "premiumFraction": .double(status.premiumAudience.flatMap { $0.total > 0 ? $0.value / $0.total : nil } ?? 0),
            ])
        } else {
            progress = .null
        }
        return .record([
            "status": progress,
            "prepaid": .list(prepaid.map(prepaidRecord)),
            "boosters": .list(boosters.map(boosterRecord)),
            "boosterCount": count.map { .int(Int($0)) } ?? .null,
            "loadingMore": .bool(loadingMore),
            "canLoadMore": .bool(canLoadMore),
            "giftsAvailable": .bool(giftsAvailable),
            "link": .string(link),
            "premiumColors": .list(premiumGradient.map { .string($0.hexString) }),
        ])
    }

    private static func prepaidRecord(_ prepaid: ChannelBoostStatsPrepaid) -> Value {
        let title: String
        let subtitle: String
        let art: String
        let count: Int32
        switch prepaid.prize {
        case let .premium(months):
            title = L.giveaway.typePrepaidTitle(Int(prepaid.quantity))
            subtitle = L.giveaway.typePrepaidDesc(Int(months))
            art = "boostStats:premium:\(months % 7)"
            count = prepaid.quantity
        case let .stars(stars, boosts):
            title = L.giveaway.starsPrepaidTitle(Int(stars))
            subtitle = L.giveaway.starsPrepaidDesc(Int(prepaid.quantity))
            art = "boostStats:stars"
            count = boosts
        }
        return .record([
            "id": .string(String(prepaid.id)), "title": .string(title), "subtitle": .string(subtitle),
            "art": .string(art), "countArt": .string("boostStats:prepaidCount:\(count)"),
        ])
    }

    private static func boosterRecord(_ booster: ChannelBoostStatsBooster) -> Value {
        let months = Int(round(Double(Int64(booster.expires) - Int64(booster.date)) / (86400 * 30)))
        let date = stringForFullDate(timestamp: booster.expires)
        let title: String
        let subtitle: String
        let avatar: String
        if let peer = booster.peer {
            title = peer._asPeer().displayTitle
            subtitle = L.stats.boostsExpiresOn(date)
            avatar = LoomPeerAvatars.name(peer.id)
        } else if let stars = booster.stars {
            title = L.channelBoost.boosterStars(Int(stars))
            subtitle = L.stats.boostsExpiresOn(date)
            avatar = "boostStats:starsAvatar"
        } else {
            if booster.flags.contains(.isUnclaimed) {
                title = L.channelBoost.boosterUnclaimed
            } else if booster.flags.contains(.isGiveaway) {
                title = L.channelBoost.boosterToBeDistributed
            } else {
                title = L.voiceOver.chatUnknown
            }
            subtitle = "\(L.channelBoost.boosterDuration(months)) • \(date)"
            avatar = "boostStats:anonymous:\(months > 11 ? 0 : months > 5 ? 5 : 3)"
        }
        let reason: String
        if booster.flags.contains(.isGiveaway) {
            reason = L.giveaway.boosterReasonGiveaway
        } else if booster.flags.contains(.isGift) {
            reason = L.giveaway.boosterReasonGift
        } else {
            reason = ""
        }
        return .record([
            "id": .string(booster.id), "peerId": booster.peer.map { .string(String($0.id.toInt64())) } ?? .null,
            "slug": booster.slug.map(Value.string) ?? .null, "title": .string(title), "subtitle": .string(subtitle),
            "avatar": .string(avatar), "multiplier": .int(Int(booster.multiplier)), "reason": .string(reason),
        ])
    }
}

private final class ChannelBoostStatsImages: LoomImageSource {
    func handles(_ name: String) -> Bool {
        name.hasPrefix("boostStats:")
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.split(separator: ":")
        guard parts.count >= 2 else { return nil }
        let image: CGImage?
        switch parts[1] {
        case "boost": image = theme.icons.stats_boost_boost.highlight(color: theme.colors.text)
        case "giveaway": image = theme.icons.stats_boost_giveaway.highlight(color: theme.colors.text)
        case "info": image = theme.icons.stats_boost_info.highlight(color: theme.colors.text)
        case "more": image = theme.icons.profile_more.highlight(color: theme.colors.text)
        case "lightning": image = BoostHooks.shared.iconBoostLighting().precomposed()
        case "multiplier": image = TelegramThemeHooks.shared.image(.iconBoosterMultiplier).precomposed(.white)
        case "gifts": image = TelegramThemeHooks.shared.image(.iconBoostGiveaway).precomposed(theme.colors.accent, flipVertical: true)
        case "stars": image = TelegramThemeHooks.shared.image(.iconGiveawayStars).precomposed(flipVertical: true)
        case "premium":
            guard parts.count == 3, let index = Int(parts[2]), (0..<7).contains(index) else { return nil }
            image = generateGiveawayTypeImage(TelegramThemeHooks.shared.image(.iconGiveawayRandom), colorIndex: index)
        case "prepaidCount":
            guard parts.count == 3 else { return nil }
            let accent = theme.colors.accent
            image = generalPrepaidGiveawayIcon(accent, count: .initialize(string: String(parts[2]), color: accent, font: .avatar(.text)))
        case "anonymous", "starsAvatar":
            guard size.width > 0, size.height > 0 else { return nil }
            let placeholder: EmptyAvatartType
            if parts[1] == "starsAvatar" {
                placeholder = .icon(colors: (.clear, .clear), icon: TelegramThemeHooks.shared.image(.iconGiveawayStars).precomposed(), iconSize: NSSize(width: 37, height: 37), cornerRadius: nil)
            } else {
                guard parts.count == 3, let index = Int(parts[2]), [0, 3, 5].contains(index) else { return nil }
                placeholder = .icon(colors: theme.colors.peerColors(index), icon: theme.icons.chat_filter_non_contacts_avatar, iconSize: NSSize(width: 24, height: 24), cornerRadius: nil)
            }
            let disposable = generateEmptyPhoto(size, type: placeholder, bubble: false).start(next: { update($0, false) })
            return LoomImageRequest { disposable.dispose() }
        default: return nil
        }
        update(image, false)
        return nil
    }
}
