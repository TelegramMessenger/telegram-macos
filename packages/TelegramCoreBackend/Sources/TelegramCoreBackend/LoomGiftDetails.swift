import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

public protocol LoomGiftDetails: AnyObject {
    var checkout: LoomGiftCheckout? { get set }
    var giftsContext: ProfileGiftsContext { get }
    var initialGiftSlug: String? { get }
    func addObserver(_ observer: @escaping () -> Void) -> UUID
    func removeObserver(_ id: UUID)
    var gift: StarGift { get }
    var reference: StarGiftReference? { get }
    var upgradeReference: StarGiftReference? { get }
    var prepaid: Bool { get }
    var formId: Int64? { get }
    var prepaidInvoice: BotPaymentInvoiceSource? { get }
    var active: Bool { get }
    var visibility: (StarGiftReference, Bool)? { get }
    var pin: (StarGiftReference, Bool)? { get }
    var next: ProfileGiftsContext.State.StarGift? { get }
    var excluded: Set<StarGiftReference> { get }
    var refreshRelated: (() -> Void)? { get set }
    var refreshGift: ((StarGift.UniqueGift, StarGiftOnchainSaleAction?, (() -> Void)?, ((StarGift.UniqueGift) -> Void)?) -> Void)? { get set }
    var resale: ResaleGiftsContext? { get }
    func profile(_ unique: StarGift.UniqueGift?, _ next: ProfileGiftsContext.State.StarGift?)
    func owner(_ peer: EnginePeer?, name: String?, ton: Bool)
    func parties(_ peers: [EnginePeer])
    func canHost(_ peer: EnginePeer) -> Bool
    var manages: (StarGift.UniqueGift) -> Bool { get }
    func setAuthor(_ peer: EnginePeer?)
    func setForm(_ form: BotPaymentForm)
    func setSaved(_ value: Bool)
    func setPin(_ reference: StarGiftReference, _ value: Bool)
    func startIfNeeded()
    func trackMode(_ rawValue: String, call: LoomCall)
    func dismiss(event: String, call: LoomCall)
    func openCraftAboutFromCurrent(call: LoomCall)
    func showNext(_ next: ProfileGiftsContext.State.StarGift, _ attributes: StarGiftUpgradePreview, _ form: BotPaymentForm?)
    func setAccepting(_ value: Bool)
    func acceptanceFailed()
    func refreshed(_ gift: StarGift.UniqueGift?)
    func primary(event: String, call: LoomCall)
    func prepaidDone()
    func applyUpgrade(_ converted: ProfileGiftsContext.State.StarGift, reference: StarGiftReference)
    var premium: Bool { get }
    var requiredBoost: Int { get }
    func wear(call: LoomCall, apply: (EnginePeer, StarGift.UniqueGift) -> Signal<(String, TelegramChannel?, ChannelBoostStatus?, MyBoostStatus?), NoError>)
    func previewWear()
    func editSale(_ change: Bool, _ call: LoomCall)
    func moveToGifts()
    func offer(_ call: LoomCall)
    func performTransfer(event: String, call: LoomCall, send: @escaping (Bool, PeerId) -> Signal<Never, TransferStarGiftError>?)
    func theme(_ event: String, _ call: LoomCall, apply: @escaping (PeerId, StarGift.UniqueGift) -> Signal<Void, NoError>)
    func showModels(sectionName: String, call: LoomCall)
    func presentValue(_ call: LoomCall) -> (StarGift.Gift, StarGift.UniqueGift.ValueInfo) -> Void
    func openSender(call: LoomCall)
    func authorMenu(_ peer: EnginePeer, _ about: EnginePeerCachedInfoItem<String?>, _ call: LoomCall)
    func openTablePeer(target: String, call: LoomCall)
    func deleteOriginalInfo(_ details: Value, call: LoomCall, remove: @escaping (StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError>)
    func openOnSale(call: LoomCall)
    var ownerPeer: EnginePeer? { get }
    var isWorn: Bool { get }
    var ownerCreatedGroup: Bool { get }
    var hasGiftPurpose: Bool { get }
    var restrictsResale: Bool { get }
    var liquidGlass: Bool { get }
    func allowsMove(_ gift: StarGift.UniqueGift) -> Bool
    func allowsOffer(_ gift: StarGift.UniqueGift) -> Bool
    associatedtype Gift: LoomReceivedGift
    var giftInput: Gift? { get }
    var giftMode: (String, String) { get }
    var giftState: (converted: Bool, accepts: Bool, confirming: Bool, canManage: Bool, next: Bool, dropped: Bool) { get }
    var toPeerId: PeerId { get }
    var upgradePreview: StarGiftUpgradePreview? { get }
    var hasUpgradeForm: Bool { get }
    var transactionTitle: String? { get }
    var profileSaved: Bool? { get }
    var sourcePeer: EnginePeer? { get }
    var authorAddress: String? { get }
    var ownerIdentity: (String?, Bool) { get }
    var dateSettings: Value { get }
    func party(_ id: PeerId) -> EnginePeer?
    func allowsListing(_ gift: StarGift.UniqueGift) -> Bool
    func transferAddress(_ name: String) -> String?
    func ownerStatusWidth(_ peer: EnginePeer) -> Int?
    var headerAssets: LoomRecord { get }
}

private func listingPrice(_ gift: StarGift.UniqueGift) -> CurrencyAmount? {
    gift.resellAmounts?.first { $0.currency == (gift.resellForTonOnly ? .ton : .stars) }
}

extension LoomAppDataAccountBackend {
    func giftDetails(_ call: LoomCall) -> (any LoomGiftDetails)? {
        hooks.hostObject("giftDetails", call) as? any LoomGiftDetails
    }

    private func reloadedGift(_ slug: String) -> Signal<StarGift.UniqueGift?, NoError> {
        engine.payments.getUniqueStarGift(slug: slug) |> map(Optional.init) |> `catch` { _ in .single(nil) }
    }

    private func upgradeForm(_ reference: StarGiftReference) -> Signal<BotPaymentForm, BotPaymentFormRequestError> {
        engine.payments.fetchBotPaymentForm(source: .starGiftUpgrade(keepOriginalInfo: false, reference: reference), themeParams: nil)
    }

    private func originalGiftInfo(_ host: any LoomGiftDetails, _ gift: StarGift.UniqueGift) -> Value? {
        guard !host.giftState.dropped else { return nil }
        for case let .originalInfo(sender, recipient, date, text, entities) in gift.attributes {
            var info: LoomRecord = ["recipient": .string(host.party(recipient)?._asPeer().displayTitle ?? ""),
                "recipientId": .integer(recipient.toInt64()), "date": .integer(date), "now": .int(Int(Date().timeIntervalSince1970)),
                "dates": host.dateSettings, "canDelete": .bool(host.giftInput?.dropOriginalDetailsStars != nil)]
            if let sender, let peer = host.party(sender) {
                info["senderId"] = .integer(sender.toInt64())
                info["sender"] = .string(peer._asPeer().displayTitle)
            }
            if let text { info["text"] = .string(text); info["entities"] = hooks.displayEntities(entities ?? []) }
            return .record(info)
        }
        return nil
    }

    private func detailRecord(_ host: any LoomGiftDetails, _ id: PeerId) -> Value {
        let (mode, analytics) = host.giftMode, state = host.giftState, input = host.giftInput
        var data: LoomRecord = ["ready": true, "mode": .string(mode), "converted": .bool(state.converted),
            "analytics": .string(analytics), "acceptsOnchainGift": .bool(state.accepts), "isConfirmingOnchainSale": .bool(state.confirming),
            "transactionTitle": .optionalString(host.transactionTitle), "canManageOwner": .bool(state.canManage),
            "hasNextUpgrade": .bool(state.next), "hasUpgradeForm": .bool(host.hasUpgradeForm), "profileSaved": host.profileSaved.map(Value.bool) ?? .null]
        var header = host.headerAssets
        header["linkPrefix"] = .string(hooks.context?.meUrlPrefix ?? "https://t.me/")
        header["author"] = .optionalString(host.authorAddress)
        if mode == "preview", let peer = host.sourcePeer { header["infoPeerName"] = .optionalString(peer._asPeer().displayTitle) }
        var table: LoomRecord = [:]
        let (name, ton) = host.ownerIdentity
        table["isTonOwner"] = .bool(ton)
        if let owner = host.ownerPeer {
            let width = host.ownerStatusWidth(owner)
            let text = owner._asPeer().displayTitle
            table["owner"] = ["title": .string(String(decoding: text.utf16.prefix(400_000), as: UTF16.self)),
                "leftAvatar": .string(hooks.avatarName(owner.id)), "rightStatusWidth": .int(width ?? 0),
                "rightStatus": .string(width == nil ? "" : "starGiftNft:status:\(owner.id.toInt64())")]
        } else if let name {
            table["ownerName"] = .string(name)
            if ton { table["transferAddress"] = .optionalString(host.transferAddress(name)) }
        }
        if mode == "upgrade" || mode == "giftUpgrade" {
            var pricing: LoomRecord = [:]
            if case let .generic(item) = host.gift { pricing["stars"] = .optionalInt(item.upgradeStars) }
            if let preview = host.upgradePreview {
                pricing["prepaidStars"] = .optionalInt(input?.upgradeStars)
                pricing["next"] = .list(preview.nextPrices.map { ["date": .integer($0.date), "stars": .integer($0.stars)] })
                pricing["last"] = .optionalInt(preview.prices.last?.stars)
                pricing["now"] = .int(Int(Date().timeIntervalSince1970 + (hooks.context?.timeDifference ?? 0)))
            }
            data["upgradePricing"] = .record(pricing)
        }
        let unique: StarGift.UniqueGift? = if case let .unique(item) = host.gift { item } else { nil }
        if let input, let text = input.text, !text.isEmpty {
            let sender = input.nameHidden ? nil : input.sender
            var message: LoomRecord = ["text": .string(text), "entities": hooks.displayEntities(input.entities ?? [])]
            if mode == "quickLook", unique != nil, input.nameHidden || sender != nil {
                header["giftSender"] = .optionalString(sender?._asPeer().displayTitle)
                message["avatar"] = .string(sender.map { hooks.avatarName($0.id) } ?? "")
                header["giftMessage"] = .record(message)
            } else { table["giftText"] = .record(message) }
        }
        data["hasUniqueGift"] = .bool(unique != nil)
        data["hasGiftAddress"] = .bool(unique?.giftAddress != nil)
        data["giftAddress"] = .string(unique?.giftAddress ?? "")
        data["hasHostPeer"] = .bool(unique?.hostPeerId != nil)
        if case .address = unique?.owner { data["ownerIsAddress"] = .bool(true) } else { data["ownerIsAddress"] = .bool(false) }
        header["models"] = .list((unique?.attributes ?? []).compactMap { item in
            guard case let .model(name, _, rarity, _) = item else { return nil }
            return .record(["name": .string(name), "isPermille": .bool(rarity.isPermille)])
        })
        if let gift = unique {
            header["uniqueTitle"] = .string(gift.title)
            header["uniqueNumber"] = .int(Int(gift.number))
            if mode == "previewWear", let peer = host.sourcePeer {
                header["wearGift"] = ["title": .string(gift.title), "number": .integer(gift.number)]
                header["wearPeerTitle"] = .optionalString(peer._asPeer().displayTitle)
                header["avatarKey"] = .string(hooks.avatarName(peer.id))
            }
            if state.converted {
                table["attributes"] = Self.giftTraits(gift)
                table["availability"] = ["issued": .integer(gift.availability.issued), "total": .integer(gift.availability.total)]
                if let amount = gift.valueAmount, let currency = gift.valueCurrency {
                    table["valueAmount"] = .integer(amount)
                    table["usdCents"] = .optionalInt(gift.valueUsdAmount)
                    table["weekAgoUsdCents"] = .optionalInt(gift.valueWeekAgoUsdAmount)
                    table["valueCurrency"] = .string(currency)
                }
                table["originalInfo"] = originalGiftInfo(host, gift)
            }
            let manages = host.manages(gift)
            let prices = gift.resellAmounts ?? [], price = listingPrice(gift)
            if host.reference != nil || (gift.isListedOnchain && manages),
               let sale = gift.usesOnchainSale ? prices.first(where: { $0.currency == .ton }) : price {
                header["onSale"] = .record(["ton": .bool(sale.currency == .ton), "value": .int(Int(sale.amount.value)), "nanos": .int(Int(sale.amount.nanos))])
            }
            let owner = host.ownerPeer
            if data["mode"]?.text == "quickLook" {
                let listing = gift.usesOnchainSale ? prices.first { $0.currency == .ton } : price
                data["listing"] = listing.map { ["currency": .string($0.currency == .ton ? "ton" : "stars"), "value": .integer($0.amount.value)] } ?? .null
                data["allowsListing"] = .bool(!gift.usesOnchainSale && listing != nil && host.allowsListing(gift))
                data["fixedSale"] = .bool(gift.flags.contains(.isFixedSale))
                data["buyingForSelf"] = .bool(host.toPeerId == id)
                header["quickAction"] = .record([
                    "hasAddress": .bool(gift.giftAddress != nil),
                    "hostIsAccount": .bool(gift.hostPeerId == id),
                    "peerIsAccount": .bool(owner?.id == id),
                    "peerIsHost": .bool(owner != nil && owner?.id == gift.hostPeerId),
                    "canManagePeer": .bool(owner.map(host.canHost) ?? false),
                    "hasGiftPurpose": .bool(host.hasGiftPurpose),
                    "restrictsResale": .bool(host.restrictsResale),
                    "hasStarsListing": .bool(prices.contains { $0.currency == .stars || $0.currency == .ton }),
                    "weared": .bool(host.isWorn),
                    "backdropLightness": header["backdropLightness"] ?? .null,
                    "liquidGlass": .bool(host.liquidGlass)
                ])
            }
            if data["mode"]?.text != "previewWear" {
                let peer = gift.owner?.peerId
                data["menu"] = .record([
                    "ownerIsAccount": .bool(peer == id), "market": .bool(host.resale != nil), "minOfferStars": .optionalInt(gift.minOfferStars),
                    "ownerIsPeer": .bool(peer != nil),
                    "ownerIsGroupCreator": .bool(peer != nil && host.ownerCreatedGroup),
                    "pinned": host.pin.map { .bool($0.1) } ?? .null,
                    "isThemeAvailable": .bool(gift.flags.contains(.isThemeAvailable)),
                    "isMySale": .bool(gift.isMySale),
                    "hasCraftChance": .bool(gift.craftChancePermille != nil),
                    "usesOnchainSale": .bool(gift.usesOnchainSale),
                    "isListedOnchain": .bool(gift.isListedOnchain),
                    "canChangeOnchainSalePrice": .bool(gift.canChangeOnchainSalePrice),
                    "hasResalePrice": .bool(price != nil),
                    "manages": .bool(manages),
                    "restrictsResale": .bool(host.restrictsResale),
                    "canMoveToGifts": .bool(!gift.usesOnchainSale && !host.restrictsResale && host.allowsMove(gift)),
                    "canOfferOnchain": .bool(!host.restrictsResale && host.allowsOffer(gift)),
                    "canManage": .bool(host.reference != nil),
                    "hasOwner": .bool(owner != nil)
                ])
            }
        }
        if state.converted { data["table"] = .record(table) }
        data["header"] = .record(header)
        return .record(data)
    }

    func observeGiftDetails(_ host: any LoomGiftDetails, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let jobs = DisposableSet(), owners = MetaDisposable(), parties = MetaDisposable()
        let profile = host.giftsContext, id = engine.account.peerId
        let upgrades = ProfileGiftsContext(account: engine.account, peerId: id, filter: [.displayed, .hidden, .limitedUpgradable])
        jobs.add(owners)
        jobs.add(parties)
        host.checkout = giftCheckout
        let refresh = MetaDisposable()
        jobs.add(refresh)
        host.refreshGift = { [weak host, self] gift, action, release, completed in
            guard let host else { return }
            let indexed: Bool
            switch action {
            case .cancel, .changePrice: indexed = true
            default: indexed = false
            }
            let reference = host.reference ?? .slug(slug: gift.slug)
            var request = reloadedGift(gift.slug)
            if let action {
                host.setAccepting(true)
                let poll = request |> then(Signal<StarGift.UniqueGift?, NoError>.complete() |> delay(2, queue: .mainQueue()))
                request = (poll |> restart) |> mapToSignal { [engine, manages = host.manages] updated -> Signal<StarGift.UniqueGift?, NoError> in
                    guard let updated else { return .complete() }
                    let matches: Bool
                    switch action {
                    case let .buy(_, recipient, _, _, _), let .buyStarsListing(_, recipient, _, _, _):
                        guard !updated.isListedOnchain else { return .complete() }
                        let buyer = recipient ?? id
                        if let peer = updated.owner?.peerId { matches = peer == buyer }
                        else if buyer == id { matches = manages(updated) }
                        else if case let .address(address) = updated.owner {
                            return engine.wallet.getUserAddresses(addresses: [address])
                            |> filter { $0.contains { $0.userId == buyer } } |> map { _ in updated } |> `catch` { _ in .complete() }
                        } else { return .complete() }
                    case .cancel:
                        matches = updated.id == gift.id && updated.slug == gift.slug && !updated.isListedOnchain
                            && (updated.owner?.peerId == id || (!updated.isMySale && manages(updated)))
                    case let .list(amount), let .changePrice(amount):
                        matches = updated.isListedOnchain && updated.resellAmounts?.first(where: { $0.currency == .ton })?.amount.value == amount && manages(updated)
                    }
                    return matches ? .single(updated) : .complete()
                } |> take(1) |> timeout(60, queue: .mainQueue(), alternate: .single(nil))
            }
            let receive: (StarGift.UniqueGift?) -> Void = { [weak host] updated in
                if indexed, let updated {
                    if action == .cancel { profile.updateUniqueGiftLocally(reference: reference, gift: updated, confirmed: true) }
                    release?()
                }
                guard let host, !indexed || host.active else { return }
                host.resale?.reload()
                guard case let .unique(current) = host.gift, current.slug == gift.slug else { return }
                if action != nil { host.setAccepting(false) }
                if action != nil || updated != nil { host.refreshed(updated) }
                guard let updated else { return }
                if !indexed { release?() }
                completed?(updated)
            }
            let delivery = request |> deliverOnMainQueue
            if indexed {
                refresh.set(nil)
                _ = delivery.startStandalone(next: receive)
            } else {
                refresh.set(delivery.start(next: receive))
            }
        }
        if let author = host.gift.releasedBy {
            jobs.add((engine.data.get(EngineItem.Peer.Peer(id: author)) |> deliverOnMainQueue).start(next: { [weak host] in host?.setAuthor($0) }))
        }
        if let ref = host.upgradeReference, !host.prepaid {
            jobs.add((upgradeForm(ref) |> deliverOnMainQueue).start(next: { [weak host] in host?.setForm($0) }))
        }
        var lastGift: StarGift.UniqueGift?, excluded = host.excluded
        var options: [ProfileGiftsContext.State.StarGift] = []
        func next(_ skipped: Set<StarGiftReference>) -> ProfileGiftsContext.State.StarGift? {
            options.first { item in item.reference.map { !skipped.contains($0) } == true }
        }
        host.refreshRelated = { [weak host, engine] in
            guard let host else { return }
            if excluded != host.excluded {
                excluded = host.excluded
                host.profile(nil, next(excluded))
            }
            guard case let .unique(gift) = host.gift else {
                lastGift = nil
                owners.set(nil)
                parties.set(nil)
                return
            }
            guard lastGift != gift else { return }
            lastGift = gift
            var owner: PeerId?, name: String?, ton = false
            switch gift.owner {
            case let .peerId(peerId): owner = peerId
            case let .name(value): name = value
            case let .address(value): name = value; ton = true
            case .none: break
            }
            if gift.owner == nil {
                owners.set(nil)
            } else {
                let direct = owner != nil
                if !direct, let candidate = gift.hostPeerId, !gift.isListedOnchain || (candidate == id && gift.giftAddress != nil && host.manages(gift)) {
                    owner = candidate
                }
                let source: Signal<EnginePeer?, NoError> = owner.map { engine.data.subscribe(EngineItem.Peer.Peer(id: $0)) } ?? .single(nil)
                owners.set((source |> deliverOnMainQueue).start(next: { [weak host] peer in
                    guard let host else { return }
                    host.owner(peer.flatMap { direct || host.canHost($0) ? $0 : nil }, name: name, ton: ton)
                }))
            }
            parties.set(nil)
            for case let .originalInfo(sender, recipient, _, _, _) in gift.attributes {
                let signals = [recipient, sender].compactMap { $0 }.map { engine.data.subscribe(EngineItem.Peer.Peer(id: $0)) }
                parties.set((combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak host] peers in host?.parties(peers.compactMap { $0 }) }))
                break
            }
        }
        jobs.add(combineLatest(queue: .mainQueue(), profile.state, upgrades.state).start(next: { [weak host] items, upgradeState in
            guard let host else { return }
            options = upgradeState.filteredGifts
            let current = items.gifts.lazy.compactMap { item -> StarGift.UniqueGift? in
                if case let .unique(gift) = item.gift, gift.slug == host.initialGiftSlug { return gift }
                return nil
            }.first
            host.profile(current, next(host.excluded))
        }))
        host.startIfNeeded()
        host.refreshRelated?()
        let update = { [weak host, weak self] in
            if let self, let host { emit(LoomAppDataUpdate(self.detailRecord(host, id))) }
        }
        let observer = host.addObserver(update)
        update()
        return { [weak host] in
            host?.removeObserver(observer)
            host?.refreshRelated = nil
            jobs.dispose()
            withExtendedLifetime(upgrades) {}
        }
    }

    func detailAction(_ host: any LoomGiftDetails, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        let profile = host.giftsContext
        switch requestAction.fields {
        case .trackGiftMode(let key): host.trackMode(key, call: call)
        case .dismissGift(let key): host.dismiss(event: key, call: call)
        case .acceptGiftDetail(let key):
            guard host.active else { return }
            if host.giftState.accepts, host.profileSaved == false, case let .message(message) = host.reference {
                host.setAccepting(true)
                _ = (engine.payments.acceptOnchainStarGift(messageId: message) |> deliverOnMainQueue).startStandalone(next: { [weak host] accepted in
                    if accepted { profile.reload() }
                    guard let host else { return }
                    host.setAccepting(false)
                    guard host.active else { return }
                    if accepted { call.send(key, []) } else { host.acceptanceFailed() }
                })
            } else { host.primary(event: key, call: call) }
        case .giftPeer(let key): host.openTablePeer(target: key, call: call)
        case .giftTheme(let key): host.theme(key, call) { [engine] in engine.themes.setChatTheme(peerId: $0, chatTheme: .gift(.unique($1), [])) }
        case .craftGift: host.openCraftAboutFromCurrent(call: call)
        case .giftSender: host.openSender(call: call)
        case .dropOriginal:
            guard case let .unique(gift) = host.gift, let details = originalGiftInfo(host, gift) else { return }
            host.deleteOriginalInfo(details, call: call) { [engine] in engine.payments.dropStarGiftOriginalDetails(reference: $0) }
        case .giftSale: host.openOnSale(call: call)
        case .giftOffer: host.offer(call)
        case .editGiftSale(let inputChangePrice): host.editSale(inputChangePrice, call)
        case .toggleSaved:
            guard let (ref, saved) = host.visibility else { return }
            profile.updateStarGiftAddedToProfile(reference: ref, added: !saved)
            host.setSaved(!saved)
        case .togglePin:
            guard let (ref, pinned) = host.pin else { return }
            profile.updateStarGiftPinnedToTop(reference: ref, pinnedToTop: !pinned)
            host.setPin(ref, !pinned)
        case .toggleWear: host.previewWear()
        case .presentTransfer(let key):
            let ref = host.reference
            host.performTransfer(event: key, call: call) { prepaid, id in
                ref.map { profile.transferStarGift(prepaid: prepaid, reference: $0, peerId: id) }
            }
        case .moveToGifts: host.moveToGifts()
        case .giftTrait(let key): host.showModels(sectionName: key, call: call)
        case .giftValue(let key):
            guard case let .unique(unique) = host.gift else { return call.send(key, []) }
            let show = host.presentValue(call)
            let source = combineLatest(engine.payments.cachedStarGifts() |> take(1), engine.payments.getUniqueStarGiftValueInfo(slug: unique.slug))
            _ = (source |> take(1) |> deliverOnMainQueue).startStandalone(next: { gifts, value in
                if let value {
                    for case let .generic(gift) in gifts ?? [] where gift.id == unique.giftId { show(gift, value); break }
                }
            }, completed: { call.send(key, []) })
        default: break
        }
    }

    func detailWrite(_ host: any LoomGiftDetails, _ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        switch requestWrite.fields {
        case .nextUpgrade:
            guard let next = host.next, let ref = next.reference else { return call.fail("unavailable") }
            let form = upgradeForm(ref) |> map(Optional.init) |> `catch` { error -> Signal<BotPaymentForm?, BotPaymentFormRequestError> in
                if case .noPaymentNeeded = error { return .single(nil) }
                return .fail(error)
            }
            let giftId: Int64
            switch next.gift {
            case let .generic(gift): giftId = gift.id
            case let .unique(gift): giftId = gift.id
            }
            let traits = engine.payments.starGiftUpgradePreview(giftId: giftId) |> castError(BotPaymentFormRequestError.self)
            complete(call, combineLatest(traits, form), value: { [weak host] attributes, form in
                if let attributes { host?.showNext(next, attributes, form) }
                return .null
            })
        case .unlist:
            unlist(host, call)
        case .upgradeGift(let inputKeepOriginalInfo):
            guard host.active else { return call.reply("unavailable") }
            call.waiveTimeout()
            _ = (LoomAppDataAccountHooks.balance(hooks.context?.starsContext) |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak host, engine] balance in
                guard let host, host.active, balance != nil else { return call.reply("unavailable") }
                if let ref = host.upgradeReference {
                    let signal = host.giftsContext.upgradeStarGift(formId: host.formId, reference: ref, keepOriginalInfo: inputKeepOriginalInfo)
                    _ = (signal |> deliverOnMainQueue).startStandalone(next: { [weak host] converted in
                        host?.applyUpgrade(converted, reference: ref)
                        call.reply("upgraded")
                    }, error: { _ in call.fail("failed") }, completed: { call.reply(.null) })
                } else if let source = host.prepaidInvoice {
                    let signal = engine.payments.fetchBotPaymentForm(source: source, themeParams: nil)
                    |> mapToSignal { form in
                        engine.payments.sendStarsPaymentForm(formId: form.id, source: source) |> mapError { _ in BotPaymentFormRequestError.generic }
                    }
                    _ = (signal |> deliverOnMainQueue).startStandalone(next: { [weak host] _ in
                        host?.prepaidDone()
                        call.reply("prepaid")
                    }, error: { _ in call.fail("failed") }, completed: { call.reply(.null) })
                } else { call.reply("unavailable") }
            })
        case .wear:
            host.wear(call: call) { peer, gift in
                typealias Outcome = (String, TelegramChannel?, ChannelBoostStatus?, MyBoostStatus?)
                let failed: Outcome = ("failed", nil, nil, nil)
                func acknowledged<E>(_ request: Signal<Never, E>) -> Signal<Outcome, NoError> {
                    request |> map { _ in failed } |> then(.single(("applied", nil, nil, nil))) |> `catch` { _ in .single(failed) }
                }
                var owner = gift.hostPeerId
                if case let .peerId(id) = gift.owner { owner = id }
                guard owner == peer.id else { return .single(failed) }
                if case let .channel(channel) = peer {
                    if Int(channel.approximateBoostLevel ?? 0) < host.requiredBoost {
                        return combineLatest(engine.peers.getChannelBoostStatus(peerId: channel.id), engine.peers.getMyBoostStatus())
                        |> take(1) |> map { stats, mine -> Outcome in
                            guard let stats else { return failed }
                            return ("boostRequired", channel, stats, mine)
                        } |> then(.single(failed)) |> take(1)
                    }
                    return acknowledged(engine.peers.updatePeerStarGiftStatus(peerId: channel.id, starGift: gift, expirationDate: nil))
                }
                guard case .user = peer, peer.id == engine.account.peerId else { return .single(failed) }
                guard host.premium else { return .single(("premiumRequired", nil, nil, nil)) }
                return acknowledged(engine.accountData.setStarGiftStatusWithResult(starGift: gift, expirationDate: nil))
            }
        default: call.fail("unavailable")
        }
    }

    private func unlist(_ host: any LoomGiftDetails, _ call: LoomCall) {
        guard case let .unique(gift) = host.gift, !gift.usesOnchainSale else { return call.fail("cancelled") }
        if listingPrice(gift) != nil, host.manages(gift) {
            call.waiveTimeout()
            let request = engine.payments.updateStarGiftResalePrice(reference: .slug(slug: gift.slug), price: nil)
            _ = (request |> deliverOnMainQueue).startStandalone(error: { _ in call.fail("failed") }, completed: { [weak host] in
                host?.refreshGift?(gift, nil, nil, nil)
                call.reply()
            })
            return
        }
        guard let ref = host.reference, gift.hostPeerId == nil || gift.giftAddress == nil, gift.resellAmounts?.contains(where: { $0.currency == .stars || $0.currency == .ton }) == true else { return call.fail("cancelled") }
        let profile = host.giftsContext, id = engine.account.peerId
        let own = profile.peerId == id && gift.owner?.peerId == id
        let request = profile.updateStarGiftResellPrice(reference: ref, price: nil, id: gift.id)
        |> beforeCompleted { [weak host] in
            guard own, case let .unique(latest) = host?.gift, latest.id == gift.id, latest.owner?.peerId == id, !latest.usesOnchainSale else { return }
            let unlisted = latest.withResellAmounts(nil).withResellForTonOnly(false)
            profile.updateUniqueGiftLocally(reference: ref, gift: unlisted, confirmed: true)
        }
        |> `catch` { [self] error -> Signal<Never, UpdateStarGiftPriceError> in
            guard own, !gift.slug.isEmpty, case .generic = error else { return .fail(error) }
            return reloadedGift(gift.slug) |> castError(UpdateStarGiftPriceError.self)
            |> mapToSignal { fresh -> Signal<Never, UpdateStarGiftPriceError> in
                guard let fresh, fresh.id == gift.id, fresh.slug == gift.slug, fresh.owner?.peerId == id,
                      fresh.resellAmounts?.isEmpty != false, !fresh.isListedOnchain, !fresh.isMySale else { return .fail(error) }
                profile.updateUniqueGiftLocally(reference: ref, gift: fresh, confirmed: true)
                return .complete()
            }
        }
        call.waiveTimeout()
        _ = (request |> deliverOnMainQueue).startStandalone(error: { _ in call.fail("failed") }, completed: { call.reply() })
    }
}
