import Foundation
import InputDataUI
import LoomApp
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class GiftOfferRequest: LoomScreenLibrary, LoomPageBackend {
    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .sendGiftOffer(inputPeerId, inputSlug, inputCurrency, inputAmount, inputDuration, inputFee) = write.fields else { return false }
        guard let id = Int64(inputPeerId).map(EnginePeer.Id.init), let duration = Int32(exactly: inputDuration) else {
            call.fail("invalid")
            return true
        }
        let currency: CurrencyAmount.Currency = inputCurrency == "TON" ? .ton : .stars
        if StarGift.UniqueGift.resaleOnlyForStars, currency == .ton {
            call.fail("failed")
            return true
        }
        let offer = CurrencyAmount(amount: StarsAmount(value: Int64(inputAmount), nanos: 0), currency: currency)
        let key = PendingPurchases.Key(backend.engine.account, .slug("offer/\(inputSlug)"))
        if PendingPurchases.shared.run(key, receive: { (_: Never?) in }) { call.fail("pending"); return true }
        call.complete(PendingPurchases.shared.payment(key, blocked: .fail("failed")) {
            backend.engine.payments.sendStarGiftOffer(peerId: id, slug: inputSlug, amount: offer, duration: duration, allowPaidStars: inputFee.map(Int64.init)) |> mapError { _ in "failed" }
        })
        return true
    }
}

extension GiftPresentation {
    private func reloadedGift(_ slug: String) -> Signal<StarGift.UniqueGift?, NoError> {
        context.engine.payments.getUniqueStarGift(slug: slug) |> map(Optional.init) |> `catch` { _ in .single(nil) }
    }

    private func upgradeForm(_ reference: StarGiftReference) -> Signal<BotPaymentForm, BotPaymentFormRequestError> {
        context.engine.payments.fetchBotPaymentForm(source: .starGiftUpgrade(keepOriginalInfo: false, reference: reference), themeParams: nil)
    }

    private func originalGiftInfo(_ gift: StarGift.UniqueGift) -> Value? {
        guard !state.droppedInfo else { return nil }
        for case let .originalInfo(sender, recipient, date, text, entities) in gift.attributes {
            var info: LoomRecord = ["recipient": .string(state.peerMap[recipient]?._asPeer().displayTitle ?? ""),
                "recipientId": .integer(recipient.toInt64()), "date": .integer(date), "now": .int(Int(Date().timeIntervalSince1970)),
                "dates": LoomDateSettings.value, "canDelete": .bool(state.dropDetailsStars != nil)]
            if let sender, let peer = state.peerMap[sender] {
                info["senderId"] = .integer(sender.toInt64())
                info["sender"] = .string(peer._asPeer().displayTitle)
            }
            if let text { info["text"] = .string(text); info["entities"] = LoomInputRichText.displayRecords(entities ?? []) }
            return .record(info)
        }
        return nil
    }

    private func detailRecord() -> Value {
        let (mode, analytics) = state.source.screenPresentation, input = state.purpose?.giftDetails, id = context.peerId
        let restrictsResale = StarGift.UniqueGift.resaleOnlyForStars
        var data: LoomRecord = ["ready": true, "mode": .string(mode), "converted": .bool(state.converted),
            "analytics": .string(analytics.rawValue), "acceptsOnchainGift": .bool(state.acceptsOnchainGift), "isConfirmingOnchainSale": .bool(state.isConfirmingOnchainSale),
            "transactionTitle": .optionalString(state.transaction?.title), "canManageOwner": .bool(state.canManageOwner),
            "hasNextUpgrade": .bool(state.takeNextUpgradeGift != nil), "hasUpgradeForm": .bool(state.upgradeForm != nil), "profileSaved": (state.profileVisibility?.saved).map(Value.bool) ?? .null]
        var header = headerAssets
        header["linkPrefix"] = .string(context.meUrlPrefix)
        header["author"] = .optionalString(state.author.map { $0.addressName ?? "" })
        if mode == "preview", let peer = state.source.peer { header["infoPeerName"] = .optionalString(peer._asPeer().displayTitle) }
        var table: LoomRecord = [:]
        table["isTonOwner"] = .bool(state.isTonOwner)
        if let owner = state.owner {
            let text = owner._asPeer().displayTitle
            table["owner"] = .record(LoomPeerRecord.marks(owner._asPeer(), includeLiteMode: true).merging(["id": .string(String(owner.id.toInt64())),
                "title": .string(String(decoding: text.utf16.prefix(400_000), as: UTF16.self)), "leftAvatar": .string(owner.id.avatarName)]))
        } else if let name = state.ownerName {
            table["ownerName"] = .string(name)
            if state.isTonOwner { table["transferAddress"] = .optionalString(StarsHooks.onchainGiftTransferAddress?(name)) }
        }
        if mode == "upgrade" || mode == "giftUpgrade" {
            var pricing: LoomRecord = [:]
            if let item = state.gift.generic { pricing["stars"] = .optionalInt(item.upgradeStars) }
            if case let .upgrade(_, preview, _) = state.source {
                pricing["prepaidStars"] = .optionalInt(input?.upgradeStars)
                pricing["next"] = .list(preview.nextPrices.map { ["date": .integer($0.date), "stars": .integer($0.stars)] })
                pricing["last"] = .optionalInt(preview.prices.last?.stars)
                pricing["now"] = .int(Int(Date().timeIntervalSince1970 + context.timeDifference))
            }
            data["upgradePricing"] = .record(pricing)
        }
        let unique = state.gift.unique
        if let input, let text = input.text, !text.isEmpty {
            let sender = input.nameHidden ? nil : input.sender
            var message: LoomRecord = ["text": .string(text), "entities": LoomInputRichText.displayRecords(input.entities ?? [])]
            if mode == "quickLook", unique != nil, input.nameHidden || sender != nil {
                header["giftSender"] = .optionalString(sender?._asPeer().displayTitle)
                message["avatar"] = .string(sender?.id.avatarName ?? "")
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
            header["uniqueSlug"] = .string(gift.slug)
            if mode == "previewWear", let peer = state.source.peer {
                header["wearPeerTitle"] = .optionalString(peer._asPeer().displayTitle)
                header["avatarKey"] = .string(peer.id.avatarName)
            }
            if state.converted {
                table["attributes"] = StarReceipt.giftTraits(gift)
                table["availability"] = ["issued": .integer(gift.availability.issued), "total": .integer(gift.availability.total)]
                if let amount = gift.valueAmount, let currency = gift.valueCurrency {
                    table["valueAmount"] = .integer(amount)
                    table["usdCents"] = .optionalInt(gift.valueUsdAmount)
                    table["weekAgoUsdCents"] = .optionalInt(gift.valueWeekAgoUsdAmount)
                    table["valueCurrency"] = .string(currency)
                }
                table["originalInfo"] = originalGiftInfo(gift)
            }
            let manages = manages(gift)
            let prices = gift.resellAmounts ?? [], price = gift.resell
            let listing = gift.usesOnchainSale ? prices.first { $0.currency == .ton } : price
            if reference != nil || (gift.isListedOnchain && manages),
               let sale = listing {
                header["onSale"] = .record(["ton": .bool(sale.currency == .ton), "value": .int(Int(sale.amount.value)), "nanos": .int(Int(sale.amount.nanos))])
            }
            let owner = state.owner
            if mode == "quickLook" {
                data["listing"] = listing.map { ["currency": .string($0.currency == .ton ? "ton" : "stars"), "value": .integer($0.amount.value)] } ?? .null
                data["allowsListing"] = .bool(!gift.usesOnchainSale && listing != nil && gift.allowsResaleListing())
                data["fixedSale"] = .bool(gift.flags.contains(.isFixedSale))
                data["buyingForSelf"] = .bool(toPeerId == id)
                header["quickAction"] = .record([
                    "hasAddress": .bool(gift.giftAddress != nil),
                    "hostIsAccount": .bool(gift.hostPeerId == id),
                    "peerIsAccount": .bool(owner?.id == id),
                    "peerIsHost": .bool(owner != nil && owner?.id == gift.hostPeerId),
                    "canManagePeer": .bool(owner.map(canHost) ?? false),
                    "hasGiftPurpose": .bool(input != nil),
                    "restrictsResale": .bool(restrictsResale),
                    "hasStarsListing": .bool(prices.contains { $0.currency == .stars || $0.currency == .ton }),
                    "weared": .bool(state.weared),
                    "backdropLightness": header["backdropLightness"] ?? .null,
                    "liquidGlass": .bool(Platform.current.glass.enabled)
                ])
            }
            if mode != "previewWear" {
                let peer = gift.owner?.peerId
                data["menu"] = .record([
                    "ownerIsAccount": .bool(peer == id), "market": .bool(resaleContext != nil), "minOfferStars": .optionalInt(gift.minOfferStars),
                    "ownerIsPeer": .bool(peer != nil),
                    "ownerIsGroupCreator": .bool(peer != nil && owner?._asPeer().groupAccess.isCreator == true),
                    "pinned": state.pinnedInfo.map { .bool($0.pinnedInfo) } ?? .null,
                    "pinnedOthers": .int(state.pinnedOthers),
                    "isThemeAvailable": .bool(gift.flags.contains(.isThemeAvailable)),
                    "isMySale": .bool(gift.isMySale),
                    "hasCraftChance": .bool(gift.craftChancePermille != nil),
                    "usesOnchainSale": .bool(gift.usesOnchainSale),
                    "isListedOnchain": .bool(gift.isListedOnchain),
                    "canChangeOnchainSalePrice": .bool(gift.canChangeOnchainSalePrice),
                    "hasResalePrice": .bool(price != nil),
                    "manages": .bool(manages),
                    "restrictsResale": .bool(restrictsResale),
                    "canMoveToGifts": .bool(!gift.usesOnchainSale && !restrictsResale && (AppActions.perform(.starsGiftMoveToGiftsAction, context, (context.hostWindow, gift)) ?? nil) != nil),
                    "canOfferOnchain": .bool(!restrictsResale && AppActions.perform(.starsCanMakeOnchainGiftOffer, context, gift) == true),
                    "canManage": .bool(reference != nil),
                    "hasOwner": .bool(owner != nil)
                ])
            }
        }
        if state.converted { data["table"] = .record(table) }
        data["header"] = .record(header)
        return .record(data)
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .detail else { return nil }
        let jobs = DisposableSet(), owners = MetaDisposable(), parties = MetaDisposable(), refresh = MetaDisposable()
        let engine = context.engine, id = context.peerId
        let upgrades = ProfileGiftsContext(account: context.account, peerId: id, filter: [.displayed, .hidden, .limitedUpgradable])
        [owners, parties, refresh].forEach(jobs.add)
        refreshing = refresh
        if let author = state.gift.releasedBy {
            jobs.add((engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: author)) |> deliverOnMainQueue).start(next: { [weak self] peer in self?.updateState { $0.author = peer } }))
        }
        if case let .upgrade(_, _, ref) = state.source, !prepaid {
            jobs.add((upgradeForm(ref) |> deliverOnMainQueue).start(next: { [weak self] form in self?.updateState { $0.upgradeForm = form } }))
        }
        var lastGift: StarGift.UniqueGift?, excluded = state.ignoreUpgradeGifts
        var options: [ProfileGiftsContext.State.StarGift] = []
        func next(_ skipped: Set<StarGiftReference>) -> ProfileGiftsContext.State.StarGift? {
            options.first { item in item.reference.map { !skipped.contains($0) } == true }
        }
        refreshRelated = { [weak self] in
            guard let self else { return }
            if excluded != state.ignoreUpgradeGifts {
                excluded = state.ignoreUpgradeGifts
                profile(nil, next(excluded))
            }
            guard let gift = state.gift.unique else {
                lastGift = nil
                owners.set(nil)
                parties.set(nil)
                return
            }
            guard lastGift != gift else { return }
            lastGift = gift
            var owner: EnginePeer.Id?, name: String?, ton = false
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
                if !direct, let candidate = gift.hostPeerId, !gift.isListedOnchain || (candidate == id && gift.giftAddress != nil && manages(gift)) {
                    owner = candidate
                }
                let source: Signal<EnginePeer?, NoError> = owner.map { engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) } ?? .single(nil)
                owners.set((source |> deliverOnMainQueue).start(next: { [weak self] peer in
                    guard let self else { return }
                    let owner = peer.flatMap { direct || self.canHost($0) ? $0 : nil }
                    updateState { $0.owner = owner; $0.ownerName = name; $0.isTonOwner = ton }
                }))
            }
            parties.set(nil)
            for case let .originalInfo(sender, recipient, _, _, _) in gift.attributes {
                let signals = [recipient, sender].compactMap { $0 }.map { engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) }
                parties.set((combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak self] peers in
                    self?.updateState { current in peers.forEach { if let peer = $0 { current.peerMap[peer.id] = peer } } }
                }))
                break
            }
        }
        jobs.add(combineLatest(queue: .mainQueue(), giftsContext.state, upgrades.state).start(next: { [weak self] items, upgradeState in
            guard let self else { return }
            options = upgradeState.filteredGifts
            profile(items, next(state.ignoreUpgradeGifts))
        }))
        startIfNeeded()
        refreshRelated?()
        let update = { [weak self] in if let self { emit(LoomAppDataUpdate(detailRecord())) } }
        let observer = UUID()
        observers[observer] = update
        update()
        return { [weak self] in
            self?.observers[observer] = nil
            self?.refreshRelated = nil
            jobs.dispose()
            withExtendedLifetime(upgrades) {}
        }
    }

    func refreshGift(_ gift: StarGift.UniqueGift, _ action: StarGiftOnchainSaleAction?, _ release: (() -> Void)?, _ completed: ((StarGift.UniqueGift) -> Void)?) {
        guard let refreshing else { return }
        let engine = context.engine, id = context.peerId, profile = giftsContext
        let indexed: Bool
        switch action {
        case .cancel, .changePrice: indexed = true
        default: indexed = false
        }
        let reference = reference ?? .slug(slug: gift.slug)
        var request = reloadedGift(gift.slug)
        if let action {
            setOnchainSaleConfirming(true)
            let poll = request |> then(Signal<StarGift.UniqueGift?, NoError>.complete() |> delay(2, queue: .mainQueue()))
            request = (poll |> restart) |> mapToSignal { [manages = self.manages] updated -> Signal<StarGift.UniqueGift?, NoError> in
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
        let receive: (StarGift.UniqueGift?) -> Void = { [weak self] updated in
            if indexed, let updated {
                if action == .cancel { profile.updateUniqueGiftLocally(reference: reference, gift: updated, confirmed: true) }
                release?()
            }
            guard let self, !indexed || active else { return }
            resaleContext?.reload()
            guard state.gift.unique?.slug == gift.slug else { return }
            if action != nil { setOnchainSaleConfirming(false) }
            if action != nil || updated != nil { refreshed(updated) }
            guard let updated else { return }
            if !indexed { release?() }
            completed?(updated)
        }
        let delivery = request |> deliverOnMainQueue
        if indexed {
            refreshing.set(nil)
            _ = delivery.startStandalone(next: receive)
        } else {
            refreshing.set(delivery.start(next: receive))
        }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .trackGiftMode(let key): trackMode(key, call: call)
        case .dismissGift(let key): dismiss(event: key, call: call)
        case .acceptGiftDetail(let key): accept(key, call)
        case .giftPeer(let key): openGiftProfile(key, call: call)
        case .giftTheme(let key): theme(key, call)
        case .craftGift: openCraftAboutFromCurrent(call: call)
        case .giftSender: openGiftProfile(call: call)
        case .dropOriginal:
            if let gift = state.gift.unique, let details = originalGiftInfo(gift) { deleteOriginalInfo(details, call: call) }
        case .giftSale: editSale(true, call)
        case .giftOffer: offer(call)
        case .editGiftSale(let change): editSale(change, call)
        case .toggleSaved:
            guard !state.acceptsOnchainGift, let (ref, saved) = state.profileVisibility else { break }
            giftsContext.updateStarGiftAddedToProfile(reference: ref, added: !saved)
            updateState { $0.savedToProfileOverride = !saved }
        case .togglePin:
            guard let info = state.pinnedInfo else { break }
            giftsContext.updateStarGiftPinnedToTop(reference: info.reference, pinnedToTop: !info.pinnedInfo)
            updateState { $0.pinnedInfo = .init(pinnedInfo: !info.pinnedInfo, reference: info.reference) }
        case .toggleWear: if let gift = state.gift.unique { toggleWear(gift) }
        case .presentTransfer(let key): performTransfer(event: key, call: call)
        case .moveToGifts: moveToGifts()
        case .giftTrait(let key): showModels(sectionName: key, call: call)
        case .giftValue(let key): showValue(key, call)
        case .giftAuthor:
            _ = resolveScreen(call)
            showGiftAuthorMenu(state.gift.releasedBy, context, call: call) { [weak self] in self?.openGiftAuthor($0) }
        default: return false
        }
        return true
    }

    private func accept(_ event: String, _ call: LoomCall) {
        guard active else { return }
        guard state.acceptsOnchainGift, state.profileVisibility?.saved == false, case let .message(message) = reference else { return primary(event: event, call: call) }
        let profile = giftsContext
        setOnchainSaleConfirming(true)
        _ = (context.engine.payments.acceptOnchainStarGift(messageId: message) |> deliverOnMainQueue).startStandalone(next: { [weak self] accepted in
            if accepted { profile.reload() }
            guard let self else { return }
            setOnchainSaleConfirming(false)
            guard active else { return }
            if accepted { call.send(event, []) } else { notice("failed") }
        })
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case .nextUpgrade: upgradeNext(call)
        case .unlist: unlist(call)
        case .upgradeGift(let keepOriginalInfo): upgrade(keepOriginalInfo, call)
        case .wear: wear(call: call)
        default: return false
        }
        return true
    }

    private func upgradeNext(_ call: LoomCall) {
        guard active, state.canManageOwner, let next = state.takeNextUpgradeGift, let ref = next.reference else { return call.fail("unavailable") }
        let form = upgradeForm(ref) |> map(Optional.init) |> `catch` { error -> Signal<BotPaymentForm?, BotPaymentFormRequestError> in
            if case .noPaymentNeeded = error { return .single(nil) }
            return .fail(error)
        }
        let traits = context.engine.payments.starGiftUpgradePreview(giftId: next.gift.id) |> castError(BotPaymentFormRequestError.self)
        call.complete(combineLatest(traits, form), value: { [weak self] attributes, form in
            if let attributes { self?.showNext(next, attributes, form) }
            return .bool(attributes != nil)
        })
    }

    private func upgrade(_ keepOriginalInfo: Bool, _ call: LoomCall) {
        guard active else { return call.reply("unavailable") }
        call.waiveTimeout()
        _ = (LoomAppDataAccountHooks.balance(context.starsContext) |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak self] balance in
            guard let self, active, balance != nil else { return call.reply("unavailable") }
            switch state.source {
            case let .upgrade(_, _, ref):
                let key = PendingPurchases.Key(context.account, .slug("upgrade/\(ref)")), formId = prepaid ? nil : state.upgradeForm?.id
                if PendingPurchases.shared.waits(key) { return call.fail("pending") }
                let signal = PendingPurchases.shared.payment(key, blocked: .fail(.generic)) { [giftsContext] in giftsContext.upgradeStarGift(formId: formId, reference: ref, keepOriginalInfo: keepOriginalInfo) }
                _ = (signal |> deliverOnMainQueue).startStandalone(next: { [weak self] converted in
                    self?.applyUpgrade(converted, reference: ref)
                    call.reply("upgraded")
                }, error: { _ in call.fail("failed") }, completed: { call.reply(.null) })
            case let .giftUpgrade(peer, _, hash):
                let source = BotPaymentInvoiceSource.starGiftPrepaidUpgrade(peerId: peer.id, hash: hash), engine = context.engine
                let key = PendingPurchases.Key(context.account, .slug("upgrade/\(hash)"))
                if PendingPurchases.shared.waits(key) { return call.fail("pending") }
                let signal = PendingPurchases.shared.payment(key, blocked: .fail(.generic)) {
                    engine.payments.fetchBotPaymentForm(source: source, themeParams: nil)
                    |> mapToSignal { form in
                        engine.payments.sendStarsPaymentForm(formId: form.id, source: source) |> mapError { _ in BotPaymentFormRequestError.generic }
                    }
                }
                _ = (signal |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
                    if let self, case let .giftUpgrade(peer, _, _) = state.source { context.pushChat(peer.id) }
                    call.reply("prepaid")
                }, error: { _ in call.fail("failed") }, completed: { call.reply(.null) })
            default: call.reply("unavailable")
            }
        })
    }

    func wearSignal(_ peer: EnginePeer, _ gift: StarGift.UniqueGift) -> Signal<GiftWearAction.Outcome, NoError> {
        let engine = context.engine
        guard (gift.owner?.peerId ?? gift.hostPeerId) == peer.id else { return .single(.failed) }
        if case let .channel(channel) = peer {
            if channel.approximateBoostLevel ?? 0 < context.appConfiguration.getExactInt32Value("channel_emoji_status_level_min", orElse: 8) {
                return combineLatest(engine.peers.getChannelBoostStatus(peerId: channel.id), engine.peers.getMyBoostStatus())
                |> take(1) |> map { stats, mine in stats.map { .boostRequired(channel, $0, mine) } ?? .failed } |> then(.single(.failed)) |> take(1)
            }
            return starGiftOutcome(engine.peers.updatePeerStarGiftStatus(peerId: channel.id, starGift: gift, expirationDate: nil), .applied) { _ in .failed }
        }
        guard case .user = peer, peer.id == context.peerId else { return .single(.failed) }
        guard context.isPremium else { return .single(.premiumRequired) }
        return starGiftOutcome(engine.accountData.setStarGiftStatusWithResult(starGift: gift, expirationDate: nil), .applied) { _ in .failed }
    }

    private func unlist(_ call: LoomCall) {
        guard let gift = state.gift.unique, !gift.usesOnchainSale else { return call.fail("cancelled") }
        if gift.resell != nil, manages(gift) {
            call.waiveTimeout()
            let request = context.engine.payments.updateStarGiftResalePrice(reference: .slug(slug: gift.slug), price: nil)
            _ = (request |> deliverOnMainQueue).startStandalone(error: { _ in call.fail("failed") }, completed: { [weak self] in
                self?.refreshGift(gift, nil, nil, nil)
                call.reply()
            })
            return
        }
        guard let ref = reference, gift.hostPeerId == nil || gift.giftAddress == nil, gift.resellAmounts?.contains(where: { $0.currency == .stars || $0.currency == .ton }) == true else { return call.fail("cancelled") }
        let profile = giftsContext, id = context.peerId
        let own = profile.peerId == id && gift.owner?.peerId == id
        let request = profile.updateStarGiftResellPrice(reference: ref, price: nil, id: gift.id)
        |> beforeCompleted { [weak self] in
            guard own, let latest = self?.state.gift.unique, latest.id == gift.id, latest.owner?.peerId == id, !latest.usesOnchainSale else { return }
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
