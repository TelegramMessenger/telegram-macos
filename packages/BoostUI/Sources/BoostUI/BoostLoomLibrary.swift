import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import SceneEffectHooks
import FeatureNavigation
import InputDataUI
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

public enum BoostLoomLibrary {
    public static func make(context: any AccountContextProtocol, peer: Peer, boosts: ChannelBoostStatus, myStatus: MyBoostStatus?, infoOnly: Bool, onlyFeatures: Bool, source: BoostChannelSource, presentation: TelegramPresentationTheme, environment: LoomUIEnvironment) -> (environment: LoomUIEnvironment, state: [String: Value], libraries: LoomLibraries, images: LoomPeerAvatars, meta: [String: Value]) {
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(12) })
        avatars.update([peer])

        let isGroup = peer.isGroup || peer.isSupergroup
        let locationPeerId: Value
        if case let .peer(id)? = context.globalLocationId {
            locationPeerId = .string(id.description)
        } else {
            locationPeerId = .null
        }
        let target = source.loomValue
        let linkPath = peer.addressName ?? "c/\(peer.id.id._internalGetInt64Value())"
        let link = context.meUrlPrefix + linkPath + "?boost"
        let config = AppActions.perform(.boostPremiumConfiguration, context) ?? BoostPlaceholderPremiumConfiguration()
        let peerNameColors = context.peerNameColors
        let nameColors: [Value] = peerNameColors.displayOrder.map { color in
            peerNameColors.nameColorsChannelMinRequiredBoostLevel[color].map { .int(Int($0)) } ?? .null
        }
        let settings: Value = .record([
            "autoTranslation": .int(Int(config.minChannelAutotranslationLevel)),
            "audioTranscription": .int(Int(config.minGroupAudioTranscriptionLevel)),
            "emojiPack": .int(Int(config.minGroupEmojiPackLevel)),
            "profileColor": .int(Int(config.minChannelProfileColorLevel)),
            "profileIcon": .int(Int(config.minChannelProfileIconLevel)),
            "linkIcon": .int(Int(config.minChannelNameIconLevel)),
            "emojiStatus": .int(Int(config.minChannelEmojiStatusLevel)),
            "wallpaper": .int(Int(config.minChannelWallpaperLevel)),
            "customWallpaper": .int(Int(config.minChannelCustomWallpaperLevel)),
            "noAds": .int(Int(config.minChannelRestrictAdsLevel)),
            "nameColors": .list(nameColors),
        ])
        let session = Session(context: context, peer: peer, boosts: boosts, myStatus: myStatus)
        let libraries = LoomLibraries([LoomTelegramLibraries.boost])
        libraries.implementSource("boost.status") { _, _, update in
            let disposable = session.status.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implement("boost.levelLabelWidth") { args in
            let text = NSAttributedString.initialize(string: args[0].text, font: .medium(13))
            let width = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural)?.size.width ?? 0
            return .double(Double(width))
        }
        libraries.implement("boost.counterWidth") { args in
            .double(Double(counterBadgeWidth(args[0].text)))
        }
        libraries.implementAction("boost.apply") { args, call in
            guard let rawSlot = args.first?.asInt, let slot = Int32(exactly: rawSlot) else { return }
            session.apply(slot: slot, call: call)
        }
        libraries.implementAction("boost.reassign") { _, call in
            let occupied = session.myStatus?.boosts.filter { $0.peer.map { $0.id != peer.id } ?? false } ?? []
            guard !occupied.isEmpty else { return }
            if let controller = BoostReassignController(context: context, peer: peer, boosts: occupied) {
                showModal(with: controller, for: window(context, call))
            }
        }
        libraries.implementAction("boost.giveaway") { _, call in
            if let controller = GiveawayModalController(context: context, peerId: peer.id, prepaid: nil, isGroup: isGroup) {
                showModal(with: controller, for: window(context, call))
            }
        }
        libraries.implementAction("boost.openPeer") { _, _ in
            AppActions.perform(.boostOpenChat, context, peer.id)
        }
        libraries.implementAction("boost.premium") { _, call in
            AppActions.perform(.featureShowPremiumBoarding, context, (window(context, call), .channelBoost(peer.id), false, nil, nil))
        }
        libraries.implementAction("boost.copyLink") { _, _ in
            copyToClipboard(link)
        }
        libraries.implementAction("boost.celebrate") { _, call in
            FeatureSceneEffectsHooks.playConfetti(for: window(context, call))
        }

        return (
            InputDataUIHooks.shared.loomEnvironment(presentation) ?? environment,
            [
                "status": session.snapshot,
                "peerTitle": .string(peer.displayTitle),
                "compactTitle": .string(peer.compactDisplayTitle),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "group": .bool(isGroup),
                "peerId": .string(peer.id.description),
                "locationPeerId": locationPeerId,
                "infoOnly": .bool(infoOnly),
                "creator": .bool(peer.groupAccess.isCreator),
                "onlyFeatures": .bool(onlyFeatures),
                "target": target,
                "boostLink": .string(link),
                "settings": settings,
            ],
            libraries,
            avatars,
            ["analytics": .string(onlyFeatures ? "boosts.features" : "boosts.overview")]
        )
    }

    public static func counterBadgeWidth(_ count: String) -> CGFloat {
        counterTextWidth(count) + BoostHooks.shared.iconBoostLighting().size.width + 20
    }

    private static let counterDigitWidth = (0...9).map { counterGlyphWidth(String($0)) }.max() ?? 0

    private static func counterTextWidth(_ count: String) -> CGFloat {
        let text = count as NSString
        return (0..<text.length).reduce(0) { width, index in
            let glyph = text.substring(with: NSRange(location: index, length: 1))
            if Int(glyph) != nil { return width + counterDigitWidth }
            if glyph == " " { return width + 4 }
            return width + counterGlyphWidth(glyph)
        }
    }

    private static func counterGlyphWidth(_ glyph: String) -> CGFloat {
        let text = NSAttributedString.initialize(string: glyph, font: .avatar(20))
        return TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1)?.size.width ?? 0
    }

    private static func window(_ context: any AccountContextProtocol, _ call: LoomCall) -> Window {
        (call.origin as? NSView)?.window as? Window ?? context.window
    }

    private final class Session {
        let status = ValuePromise<Value>(ignoreRepeated: true)
        private var boosts: ChannelBoostStatus
        private(set) var myStatus: MyBoostStatus?
        private let context: any AccountContextProtocol
        private let peerId: PeerId
        private let request = MetaDisposable()
        private var applying = false

        init(context: any AccountContextProtocol, peer: Peer, boosts: ChannelBoostStatus, myStatus: MyBoostStatus?) {
            self.context = context
            self.peerId = peer.id
            self.boosts = boosts
            self.myStatus = myStatus
            status.set(snapshot)
        }

        deinit {
            request.dispose()
        }

        var snapshot: Value {
            let slots: [Value] = (myStatus?.boosts ?? []).map { boost in
                .record([
                    "id": .int(Int(boost.slot)),
                    "peerId": boost.peer.map { .string($0.id.description) } ?? .null,
                ])
            }
            return .record([
                "level": .int(boosts.level),
                "count": .int(boosts.boosts),
                "floor": .int(boosts.currentLevelBoosts),
                "next": boosts.nextLevelBoosts.map { .int($0) } ?? .null,
                "boosted": .bool(boosts.boostedByMe),
                "slots": .list(slots),
            ])
        }

        func apply(slot: Int32, call: LoomCall) {
            guard !applying else { return }
            guard boosts.nextLevelBoosts != nil, myStatus?.boosts.contains(where: { $0.slot == slot && $0.peer == nil }) == true else {
                call.send("applied", [.bool(false)])
                return
            }
            applying = true
            let peers = context.engine.peers
            let peerId = self.peerId
            let result = peers.applyChannelBoost(peerId: peerId, slots: [slot])
            |> then(.single(nil))
            |> take(1)
            |> mapToSignal { updated -> Signal<(ChannelBoostStatus?, MyBoostStatus?), NoError> in
                guard let updated else { return .single((nil, nil)) }
                return (peers.getChannelBoostStatus(peerId: peerId) |> then(.single(nil)) |> take(1))
                |> map { ($0, updated) }
            }
            request.set((result |> deliverOnMainQueue).start(next: { [weak self] boosts, myStatus in
                guard let self else { return }
                self.applying = false
                if let myStatus {
                    self.boosts = boosts ?? self.boosts
                    self.myStatus = myStatus
                    self.status.set(self.snapshot)
                }
                call.send("applied", [.bool(myStatus != nil)])
            }))
        }
    }
}

private extension BoostChannelSource {
    var loomValue: Value {
        let kind: String
        let amount: Int32
        switch self {
        case let .nameColor(value): (kind, amount) = ("nameColor", value)
        case let .nameIcon(value): (kind, amount) = ("nameIcon", value)
        case let .profileColor(value): (kind, amount) = ("profileColor", value)
        case let .profileIcon(value): (kind, amount) = ("profileIcon", value)
        case let .emojiStatus(value): (kind, amount) = ("emojiStatus", value)
        case let .emojiPack(value): (kind, amount) = ("emojiPack", value)
        case let .wallpaper(value): (kind, amount) = ("wallpaper", value)
        case let .autotranslation(value): (kind, amount) = ("autotranslation", value)
        case let .noAds(value): (kind, amount) = ("noAds", value)
        case let .unblockText(value): (kind, amount) = ("unblockText", value)
        case let .unblockSlowmode(value): (kind, amount) = ("unblockSlowmode", value)
        case .reactions: (kind, amount) = ("reactions", 0)
        case .basic: (kind, amount) = ("basic", 0)
        case .story: (kind, amount) = ("story", 0)
        case .wearStatus: (kind, amount) = ("wearStatus", 0)
        }
        return .record(["kind": .string(kind), "amount": .int(Int(amount))])
    }
}
