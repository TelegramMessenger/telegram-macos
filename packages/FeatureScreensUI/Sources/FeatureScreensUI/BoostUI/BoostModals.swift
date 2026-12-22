import Cocoa
import SceneKit
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import LoomAppKit; import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private final class GiveawayInitBox {
    let peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool
    init(_ peerId: PeerId, _ prepaid: PrepaidGiveaway?, _ isGroup: Bool) { (self.peerId, self.prepaid, self.isGroup) = (peerId, prepaid, isGroup) }
}

public enum BoostLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("boosts.overview", bundle: .module, requiresAccount: true) { environment, args in
            guard let context = args.context, let peer = args.native("peer", as: Peer.self),
                  let boosts = args.native("boosts", as: ChannelBoostStatus.self) else { return nil }
            let myStatus: MyBoostStatus? = args.native("myStatus"), onlyFeatures: Bool = args.native("onlyFeatures") ?? false
            let source: BoostChannelSource = args.native("source") ?? .basic, presentation: TelegramPresentationTheme = args.native("theme") ?? theme
            let location: String? = if case let .peer(id)? = context.globalLocationId { String(id.toInt64()) } else { nil }
            let status = BoostStatusFacts(level: boosts.level, count: boosts.boosts, floor: boosts.currentLevelBoosts, next: boosts.nextLevelBoosts, boosted: boosts.boostedByMe,
                                          slots: (myStatus?.boosts ?? []).map { .init(id: $0.slot, peerId: $0.peer.map { String($0.id.toInt64()) }) })
            let facts = BoostOverviewFacts(
                peer: .init(id: String(peer.id.toInt64()), channelId: String(peer.id.id._internalGetInt64Value()), username: peer.addressName, title: peer.displayTitle,
                            compactTitle: peer.compactDisplayTitle, group: peer.isGroup || peer.isSupergroup, creator: peer.groupAccess.isCreator),
                target: source.facts, location: location, infoOnly: args.native("infoOnly") ?? false, onlyFeatures: onlyFeatures, linkPrefix: context.meUrlPrefix,
                colorLevels: context.peerNameColors.displayOrder.map { context.peerNameColors.nameColorsChannelMinRequiredBoostLevel[$0] })
            return LoomScreenConfiguration(environment: InputDataUIHooks.shared.loomEnvironment(presentation) ?? environment, state: ["status": status.loomValue, "facts": facts.loomValue],
                                           meta: ["analytics": .string(onlyFeatures ? "boosts.features" : "boosts.overview")])
        }
        LoomScreenRegistry.registerScreen("boost.reassign", bundle: .module, requiresAccount: true) { _, _ in LoomScreenConfiguration() }
        LoomScreenRegistry.registerScreen("boost.giftlink", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration(media: BoostPremiumScene.giftLink)
        }
        LoomScreenRegistry.registerScreen("boost.giveaway", bundle: .module, requiresAccount: true) { _, args in
            guard let peerId = args.native("peerId", as: PeerId.self) else { return nil }
            let box = GiveawayInitBox(peerId, args.native("prepaid"), args.native("isGroup") ?? false)
            return LoomScreenConfiguration(media: BoostPremiumScene.media("giveaway:scene", zPosition: -1), configure: {
                _ = ($0 as? LoomScreenController)?.hostObject("giveawayInit") { box }
            })
        }
    }

    public static func giveawayHost(_ context: any AccountContextProtocol) -> (
        initData: (LoomCall) -> (peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool)?,
        storeProducts: () -> Signal<[(id: String, currency: String, amount: Int64, multiplied: (Int) -> String)], NoError>,
        pickRecipients: (PeerId, Set<PeerId>, LoomCall, @escaping ([PeerId]) -> Void) -> Disposable,
        pickChannel: (Bool, [PeerId], LoomCall, @escaping ([PeerId]) -> Void) -> Disposable,
        pickCountries: ([String], LoomCall, @escaping ([String]) -> Void) -> Void,
        presentCheckout: (BotPaymentInvoiceSource, TelegramMediaInvoice, LoomCall, @escaping (Bool) -> Void) -> Bool,
        buyInApp: (String, Int32, AppStoreTransactionPurpose, Signal<Bool, NoError>, LoomCall, @escaping (String) -> Void) -> Disposable,
        celebrate: (LoomCall) -> Void
    ) {
        (
            initData: { ($0.ownerScreen?.hostObject("giveawayInit") as GiveawayInitBox?).map { ($0.peerId, $0.prepaid, $0.isGroup) } },
            storeProducts: {
                #if APP_STORE || DEBUG
                context.inAppPurchaseManager.availableProducts |> map { list in
                    list.map { p in (p.id, p.priceCurrencyAndAmount.currency, p.priceCurrencyAndAmount.amount, { p.multipliedPrice(count: $0) }) }
                }
                #else
                .single([])
                #endif
            },
            pickRecipients: { peerId, selected, call, done in
                let randomItem = selected.isEmpty ? nil : BoostGiveawayChooseRandomlyItem(title: L.giveaway.starChooseRandomly, color: theme.colors.accent, icon: (TelegramVectorIcons.named("Icon_Giveaway_RandomResult") ?? NSImage()).precomposed(theme.colors.accent), action: { done([]) })
                return (BoostHooks.shared.selectGiveawayRecipients(call.window(in: context), context, peerId, L.giveaway.typeSpecificModalSelectUsers, selected, randomItem) |> deliverOnMainQueue).start(next: done)
            },
            pickChannel: { isGroup, excluded, call, done in
                (BoostHooks.shared.selectGiveawayChannel(call.window(in: context), context, isGroup, excluded, L.giveaway.channelsAddSelectChannel) |> deliverOnMainQueue).start(next: done)
            },
            pickCountries: { codes, call, done in
                let valid = Set(loadCountryCodes().map(\.id))
                let selected: [Value] = codes.compactMap { valid.contains($0) ? .record(["id": .string($0)]) : nil }
                LoomScreens.present("app.country_picker", context: context, state: ["selected": .list(selected), "limit": 10], window: call.window(in: context), onResult: { result in
                    done((result.asList ?? []).compactMap { if case let .record(f) = $0 { f["id"]?.asString } else { nil } })
                })
            },
            presentCheckout: { invoice, form, call, finish in
                return LoomScreens.present("payments.checkout", context: context, native: ["source": invoice, "invoice": form], window: call.window(in: context), onResult: { finish($0 == "paid") }) != nil
            },
            buyInApp: { productId, quantity, purpose, eligibility, call, finish in
                #if APP_STORE
                let manager = context.inAppPurchaseManager, window = call.window(in: context)
                let lockDelay = MetaDisposable(), storeDisp = MetaDisposable(), req = MetaDisposable()
                var lock: ModalPresentable?
                let cleanup = { lockDelay.dispose(); storeDisp.dispose(); req.dispose(); lock?.close(); lock = nil }
                lockDelay.set((Signal<NoValue, NoError>.complete() |> delay(0.2, queue: .mainQueue())).start(completed: { [weak window] in
                    guard let window, let modal = LoomScreens.modal("premium.lock", context: context) else { return }
                    lock = modal; LoomScreens.present(modal, for: window)
                }))
                var received = false
                req.set((combineLatest(eligibility |> take(1), manager.availableProducts |> take(1)) |> deliverOnMainQueue).start(next: { allowed, products in
                    received = true
                    guard allowed, let product = products.first(where: { $0.id == productId }) else { cleanup(); finish("cancelled"); return }
                    storeDisp.set((manager.buyProduct(product, quantity: quantity, purpose: purpose) |> take(1) |> deliverOnMainQueue).start(next: { _ in
                        manager.finishAllTransactions(); _ = updatePremiumPromoConfigurationOnce(account: context.account).start(); cleanup(); finish("paid")
                    }, error: { error in
                        manager.finishAllTransactions(); cleanup()
                        switch error {
                        case .generic, .assignFailed: finish("unknown")
                        case .network: finish("network")
                        case .notAllowed: finish("notAllowed")
                        case .cantMakePayments: finish("cantMakePayments")
                        case .cancelled: finish("storeCancelled")
                        }
                    }, completed: { cleanup(); finish("cancelled") }))
                }, completed: { if !received { cleanup(); finish("cancelled") } }))
                return ActionDisposable(action: cleanup)
                #else
                finish("cancelled"); return EmptyDisposable
                #endif
            },
            celebrate: { FeatureSceneEffectsHooks.playConfetti(for: $0.window(in: context)) }
        )
    }
}

extension LoomCall {
    func window(in context: any AccountContextProtocol) -> Window {
        (origin as? NSView)?.window as? Window ?? context.window
    }
}

enum BoostPremiumScene {
    static let giftLink = media("giftLink:scene", masksToBounds: false)

    static func media(_ image: String, zPosition: CGFloat? = nil, masksToBounds: Bool? = nil) -> LoomNativeControlFactory {
        { element, _ in
            guard element.kind == .media, element.style.image == image,
                  let (view, renderer) = FeatureSceneEffectsHooks.makePremiumStarSceneView(frame: element.frame.size.bounds) else { return nil }
            if let zPosition { view.layer?.zPosition = zPosition }
            if let masksToBounds { view.layer?.masksToBounds = masksToBounds }
            return SceneView(view, renderer)
        }
    }

    private final class SceneView: LoomNativeControl {
        private let scene: (SCNView, AnyObject)
        var view: NSView { scene.0 }
        var hitPolicy: LoomNativeHitPolicy { .none }
        init(_ view: SCNView, _ renderer: AnyObject) { scene = (view, renderer) }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }
}

private struct BoostStatusFacts: LoomEncodableRecord {
    struct Slot: Encodable { let id: Int32, peerId: String? }
    let level, count, floor: Int, next: Int?, boosted: Bool, slots: [Slot]
}

private struct BoostOverviewFacts: LoomEncodableRecord {
    struct Peer: Encodable { let id, channelId: String, username: String?, title, compactTitle: String, group, creator: Bool }
    struct Target: Encodable { let kind: String, amount: Int32 }
    let peer: Peer, target: Target, location: String?, infoOnly, onlyFeatures: Bool, linkPrefix: String, colorLevels: [Int32?]
}

private extension BoostChannelSource {
    var facts: BoostOverviewFacts.Target {
        let (kind, amount): (String, Int32) = switch self {
        case let .nameColor(v): ("nameColor", v) case let .nameIcon(v): ("nameIcon", v) case let .profileColor(v): ("profileColor", v)
        case let .profileIcon(v): ("profileIcon", v) case let .emojiStatus(v): ("emojiStatus", v) case let .emojiPack(v): ("emojiPack", v)
        case let .wallpaper(v): ("wallpaper", v) case let .autotranslation(v): ("autotranslation", v) case let .noAds(v): ("noAds", v)
        case let .unblockText(v): ("unblockText", v) case let .unblockSlowmode(v): ("unblockSlowmode", v)
        case .reactions: ("reactions", 0) case .basic: ("basic", 0) case .story: ("story", 0) case .wearStatus: ("wearStatus", 0)
        }
        return .init(kind: kind, amount: amount)
    }
}
