import ChatModeTypes
import HiddenChats
import InputDataUI
import InputView
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

final class BusinessPage: LoomAppDataHost, LoomBoundLibrary {
    private typealias Item = TelegramEngine.EngineData.Item.Peer
    typealias Recipients = TelegramBusinessRecipients
    private let context: any AccountContextProtocol
    private weak var screen: LoomScreenController?
    private var avatars: (any LoomPeerAvatarSource)?, opened: Any?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("business") { self }
        avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        (self.screen, screen.images) = (screen, avatars)
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let context = self.context, engine = context.engine, account = engine.accountData, me = context.peerId, disposables = DisposableSet()
        let values: Signal<Value, NoError>
        switch request.fields {
        case .businessHours: values = opening(engine.data.subscribe(Item.BusinessHours(id: me))) |> map(Self.hours)
        case .businessLocation: values = opening(engine.data.subscribe(Item.BusinessLocation(id: me))) |> map(Self.location)
        case .timezones:
            disposables.add(account.keepCachedTimeZoneListUpdated().start())
            values = account.cachedTimeZoneList() |> filter { $0 != nil } |> map { .list(($0?.items ?? []).map { ["id": .string($0.id), "title": .string($0.title), "offset": .int(Int($0.utcOffset))] }) }
        case .businessIntro:
            values = opening(engine.data.subscribe(Item.BusinessIntro(id: me))) |> map { [weak self] cached in
                let intro: TelegramBusinessIntro? = if case let .known(value) = cached { value } else { nil }
                return ["enabled": .bool(intro != nil), "title": .string(intro?.title ?? ""), "text": .string(intro?.text ?? ""), "sticker": .string(self?.sticker(intro?.stickerFile) ?? "")]
            }
        case .greetingSticker: values = engine.stickers.randomGreetingSticker() |> deliverOnMainQueue |> map { [weak self] in .string(self?.sticker($0?.file) ?? "") }
        case .quickReplies:
            disposables.add(account.keepShortcutMessageListUpdated().start())
            values = account.shortcutMessageList(onlyRemote: false) |> map { .list($0.items.map { .record(Self.shortcut($0, context)) }) }
        case .businessLinks:
            disposables.add(account.refreshBusinessChatLinks().start())
            values = engine.data.subscribe(Item.BusinessChatLinks(id: me)) |> map { .list(($0?.links ?? []).map(Self.link)) }
        case let .businessRecipients(ids): values = recipients(ids.map(\.text))
        case .businessChatbot:
            values = opening(engine.data.get(Item.BusinessConnectedBot(id: me))) |> mapToSignal { connected -> Signal<(TelegramAccountConnectedBot?, EnginePeer?), NoError> in
                guard let connected else { return .single((nil, nil)) }
                return engine.data.get(Item.Peer(id: connected.id)) |> map { (connected, $0) }
            } |> deliverOnMainQueue |> map { [weak self] connected, peer in
                self?.avatars?.update([peer?._asPeer()].compactMap { $0 })
                return ["bot": peer.map(Self.bot) ?? .null, "connected": connected.map(Self.connected) ?? .null]
            }
        case .searchBots(""): values = .single(.null)
        case let .searchBots(query):
            values = .single(.null) |> then(engine.contacts.searchRemotePeers(query: query) |> deliverOnMainQueue |> map { [weak self] result in
                var seen: Set<EnginePeer.Id> = []
                let bots = (result.0 + result.1).prefix(5).map(\.peer).filter { $0._asPeer().isBot && seen.insert($0.id).inserted }
                self?.avatars?.update(bots.map { $0._asPeer() })
                return .list(bots.map(Self.bot))
            })
        case let .businessMessage(kind): values = message(away: kind == "away")
        default: return {}
        }
        disposables.add((values |> distinctUntilChanged |> deliverOnMainQueue).start(next: update))
        return disposables.dispose
    }
}

extension BusinessPage {
    private func opening<Setting>(_ saved: Signal<Setting, NoError>) -> Signal<Setting, NoError> { saved |> deliverOnMainQueue |> beforeNext { [weak self] in self?.opened = self?.opened ?? ($0 as Any) } }

    private func sticker(_ file: TelegramMediaFile?) -> String? { file.flatMap { screen?.stickerFiles.register($0) } }

    private func recipients(_ ids: [String]) -> Signal<Value, NoError> {
        if ids.isEmpty { return .single(.list([])) }
        let categories = ids.compactMap { id in BusinessChatPicker.category(id).map { (id, $0.peer, $0.title) } }, peerIds = ids.compactMap(Int64.init).map(EnginePeer.Id.init), engine = context.engine
        let peers = engine.data.get(EngineDataMap(peerIds.map { Item.Peer(id: $0) })), contacts = engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false))
        return combineLatest(queue: .mainQueue(), HiddenChatsContext.context(for: context.account).visibility, peers, contacts) |> map { [weak self] visibility, peers, contacts in
            let contactIds = Set(contacts.peers.map(\.id)), shown = peerIds.compactMap { id in visibility.isVisible(id) ? peers[id].flatMap { $0?._asPeer() } : nil }
            self?.avatars?.update(categories.map(\.1) + shown)
            return .list(categories.map { id, peer, title in
                ["id": .string(id), "title": .string(title), "avatar": .string(LoomPeerAvatars.name(peer.id)), "category": true, "isContact": .null]
            } + shown.map { peer in
                ["id": .string("\(peer.id.toInt64())"), "title": .string(peer.displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id)), "category": false, "isContact": .bool(contactIds.contains(peer.id)),
                 "verified": .bool(peer.isVerified), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "premium": .bool(peer.isPremium),
                 "emojiStatus": .bool(peer.emojiStatus != nil), "verificationIcon": .bool(peer.verificationIconFileId != nil)]
            })
        }
    }

    private func message(away: Bool) -> Signal<Value, NoError> {
        let context = self.context, data = context.engine.data, me = context.peerId, names = away ? ["away", "_away"] : ["hello", "_hello"]
        let saved: Signal<(Value, Int32?), NoError> = away
            ? opening(data.get(Item.BusinessAwayMessage(id: me))) |> map { ($0.map(Self.away) ?? .null, $0?.shortcutId) }
            : opening(data.get(Item.BusinessGreetingMessage(id: me))) |> map { ($0.map(Self.greeting) ?? .null, $0?.shortcutId) }
        return combineLatest(queue: .mainQueue(), saved, context.engine.accountData.shortcutMessageList(onlyRemote: false), data.subscribe(Item.Peer(id: me), Item.BusinessHours(id: me))) |> map { [weak self] saved, list, live in
            self?.avatars?.update([live.0?._asPeer()].compactMap { $0 })
            let item = list.items.first { saved.1 != nil && $0.id == saved.1 } ?? list.items.first { names.contains($0.shortcut) }
            return ["saved": saved.0, "hasHours": .bool(live.1 != nil), "shortcut": item.map { item in
                let shown: LoomRecord = ["avatar": .string(LoomPeerAvatars.name(me)), "title": .string(live.0?._asPeer().displayTitle ?? ""), "count": .int(item.totalCount)]
                return .record(Self.shortcut(item, context).merging(shown))
            } ?? .null]
        }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        let engine = context.engine, account = engine.accountData, me = context.peerId
        switch request.fields {
        case let .renameQuickReply(id, name): account.editMessageShortcut(id: Int32(clamping: id), shortcut: name)
        case let .deleteQuickReplies(ids): account.deleteMessageShortcuts(ids: ids.map { Int32(clamping: $0) })
        case let .reorderQuickReplies(ids): account.reorderMessageShortcuts(ids: ids.map { Int32(clamping: $0) }, completion: {})
        case let .renameBusinessLink(url, name):
            _ = (engine.data.get(Item.BusinessChatLinks(id: me)) |> castError(AddBusinessChatLinkError.self) |> mapToSignal { result -> Signal<TelegramBusinessChatLinks.Link, AddBusinessChatLinkError> in
                guard let link = result?.links.first(where: { $0.url == url }) else { return .complete() }
                return account.editBusinessChatLink(url: url, message: link.message, entities: link.entities, title: name.isEmpty ? nil : name)
            } |> deliverOnMainQueue).start(error: { _ in call.send("renameRefused", [.string(url)]) })
        case let .deleteBusinessLink(url): _ = account.deleteBusinessChatLink(url: url).start()
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        let data = context.engine.data, account = context.engine.accountData, me = context.peerId
        switch request.fields {
        case let .setBusinessHours(schedule):
            save(schedule.flatMap(Self.hours), Self.merged, over: data.get(Item.BusinessHours(id: me)), call) { account.updateAccountBusinessHours(businessHours: $0) }
        case let .setBusinessLocation(address, lat, lon):
            let point = lat.flatMap { lat in lon.map { TelegramBusinessLocation.Coordinates(latitude: lat, longitude: $0) } }
            let location = address.isEmpty ? nil : TelegramBusinessLocation(address: address, coordinates: point)
            save(location, Self.merged, over: data.get(Item.BusinessLocation(id: me)), call) { account.updateAccountBusinessLocation(businessLocation: $0) }
        case let .setBusinessIntro(title, text, sticker):
            let file = screen?.stickerFiles.file(sticker)
            guard sticker.isEmpty || file != nil else { return call.fail("failed") }
            let intro = title.isEmpty && text.isEmpty && file == nil ? nil : TelegramBusinessIntro(title: title, text: text, stickerFile: file)
            save(.known(intro), Self.merged, over: data.get(Item.BusinessIntro(id: me)), call, exact: intro == nil) { if case let .known(intro) = $0 { account.updateBusinessIntro(intro: intro) } else { .complete() } }
        case let .setChatbot(config):
            save(config, Self.connectedBot, Self.merged, over: data.get(Item.BusinessConnectedBot(id: me)), call) { account.setAccountConnectedBot(bot: $0) }
        case let .setBusinessMessage("away", draft):
            save(draft, Self.away, Self.merged, over: data.get(Item.BusinessAwayMessage(id: me)), call) { account.updateBusinessAwayMessage(awayMessage: $0) }
        case let .setBusinessMessage(_, draft):
            save(draft, Self.greeting, Self.merged, over: data.get(Item.BusinessGreetingMessage(id: me)), call) { account.updateBusinessGreetingMessage(greetingMessage: $0) }
        default:
            call.onCancel((account.createBusinessChatLink(message: "", entities: [], title: nil) |> deliverOnMainQueue).start(next: { call.reply(.string($0.url)) }, error: { error in
                if case .tooManyLinks = error { call.fail("limit") } else { call.fail("failed") }
            }).dispose)
        }
    }

    private var refresh: Signal<Bool, NoError> { context.engine.peers.fetchAndUpdateCachedPeerData(peerId: context.peerId) }
    private func save<Setting: Equatable>(_ mine: Setting, _ merge: @escaping (Versions<Setting>) -> Setting, over saved: Signal<Setting, NoError>, _ call: LoomCall, exact: Bool = false, by send: @escaping (Setting) -> Signal<Never, NoError>) {
        Self.save({ [seen = opened as? Setting] now in seen.map { merge(Versions(mine: mine, seen: $0, now: now)) } ?? mine }, over: saved, refresh: refresh, call, exact: exact, by: send)
    }
    private func save<Setting: Equatable>(_ draft: Value, _ read: (LoomRecord) -> Setting?, _ merge: @escaping (Versions<Setting>) -> Setting?, over saved: Signal<Setting?, NoError>, _ call: LoomCall, by send: @escaping (Setting?) -> Signal<Never, NoError>) {
        let mine = Self.record(draft).flatMap(read), seen = opened as? Setting
        guard mine != nil || draft == .null else { return call.fail("failed") }
        Self.save({ now in
            guard let mine, let seen else { return .some(mine) }
            return now.flatMap { merge(Versions(mine: mine, seen: seen, now: $0)) }.map(Optional.some)
        }, over: saved, refresh: refresh, call, by: send)
    }

    static func save<Setting: Equatable>(_ value: @escaping (Setting) -> Setting?, over saved: Signal<Setting, NoError>, refresh: Signal<Bool, NoError>, _ call: LoomCall, exact: Bool = false, by send: @escaping (Setting) -> Signal<Never, NoError>) {
        call.waiveTimeout()
        let read = refresh |> filter { $0 } |> mapToSignal { _ in saved } |> map(Optional.some) |> then(.single(nil)) |> take(1) |> deliverOnMainQueue
        call.onCancel(read.start(next: { old in
            guard let old, let value = value(old) else { return call.fail("changed") }
            let answer = send(value) |> map { _ -> Setting? in } |> then(read)
            let request = answer.start(next: { $0 == value || (!exact && $0 != nil && $0 != old) ? call.reply() : call.fail("refused") })
            call.onCancel { request.dispose(); _ = refresh.startStandalone() }
        }).dispose)
    }
}

extension BusinessPage {
    struct Versions<Setting> {
        let mine, seen, now: Setting
        func kept<Part: Equatable>(_ part: KeyPath<Setting, Part>) -> Part { mine[keyPath: part] == seen[keyPath: part] ? now[keyPath: part] : mine[keyPath: part] }
        func joined<Parts: SetAlgebra>(_ part: KeyPath<Setting, Parts>) -> Parts { now[keyPath: part].subtracting(seen[keyPath: part].subtracting(mine[keyPath: part])).union(mine[keyPath: part].subtracting(seen[keyPath: part])) }
        func recipients(_ chats: (Setting) -> Recipients) -> Recipients {
            let all = Versions<Recipients>(mine: chats(mine), seen: chats(seen), now: chats(now))
            guard all.mine.exclude == all.seen.exclude, all.now.exclude == all.seen.exclude else { return all.kept(\.self) }
            return Recipients(categories: all.joined(\.categories), additionalPeers: all.joined(\.additionalPeers), excludePeers: all.joined(\.excludePeers), exclude: all.now.exclude)
        }
    }
    static func merged(_ all: Versions<TelegramBusinessAwayMessage>) -> TelegramBusinessAwayMessage? {
        .init(shortcutId: all.kept(\.shortcutId), recipients: all.recipients(\.recipients), schedule: all.kept(\.schedule), sendWhenOffline: all.kept(\.sendWhenOffline))
    }
    static func merged(_ all: Versions<TelegramBusinessGreetingMessage>) -> TelegramBusinessGreetingMessage? {
        .init(shortcutId: all.kept(\.shortcutId), recipients: all.recipients(\.recipients), inactivityDays: all.kept(\.inactivityDays))
    }
    static func merged(_ all: Versions<TelegramAccountConnectedBot>) -> TelegramAccountConnectedBot? {
        let picked = all.mine.id != all.seen.id, chats = all.recipients { bot in
            let chats = bot.recipients
            return chats.exclude ? .init(categories: chats.categories, additionalPeers: chats.additionalPeers, excludePeers: chats.additionalPeers, exclude: true) : chats
        }
        return picked || all.now.id == all.seen.id ? .init(id: all.mine.id, recipients: chats, rights: picked ? all.mine.rights : all.joined(\.rights)) : nil
    }

    static func merged(_ all: Versions<TelegramBusinessHours?>) -> TelegramBusinessHours? {
        guard let mine = all.mine, let seen = all.seen, let now = all.now else { return all.kept(\.self) }
        let edited = days(mine), opened = days(seen), current = days(now)
        let week = edited.indices.flatMap { edited[$0] == opened[$0] ? current[$0] : edited[$0] }
        return .init(timezoneId: mine.timezoneId == seen.timezoneId ? now.timezoneId : mine.timezoneId, weeklyTimeIntervals: joined(week).map { .init(startMinute: $0.lowerBound, endMinute: $0.upperBound) })
    }
    private static func joined(_ times: [Range<Int>]) -> [Range<Int>] {
        times.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { result, next in
            if let last = result.last, last.upperBound >= next.lowerBound {
                result[result.count - 1] = last.lowerBound ..< max(last.upperBound, next.upperBound)
            } else { result.append(next) }
        }
    }
    private static func days(_ hours: TelegramBusinessHours) -> [[Range<Int>]] {
        var rest = joined(hours.weeklyTimeIntervals.filter { $0.startMinute < $0.endMinute }.map { $0.startMinute ..< $0.endMinute })
        return (0 ..< 7).map { day in
            let start = day * 1440, end = start + 1440
            var times: [Range<Int>] = []
            while let time = rest.first, time.lowerBound < end {
                rest.removeFirst()
                let cut = time.lowerBound == start ? end : end + 720
                if time.upperBound > cut, day < 6 || time.lowerBound == start {
                    rest.insert(cut ..< time.upperBound, at: 0)
                    times.append(time.lowerBound ..< cut)
                } else if time == start ..< end - 1 {
                    times.append(start ..< end)
                } else {
                    times.append(time)
                }
            }
            return times
        }
    }
    static func merged(_ all: Versions<TelegramBusinessLocation?>) -> TelegramBusinessLocation? {
        guard let mine = all.mine, let seen = all.seen, let now = all.now else { return all.kept(\.self) }
        let fields = Versions<TelegramBusinessLocation>(mine: mine, seen: seen, now: now)
        return .init(address: fields.kept(\.address), coordinates: fields.kept(\.coordinates))
    }
    static func merged(_ all: Versions<CachedTelegramBusinessIntro>) -> CachedTelegramBusinessIntro {
        if all.mine == .known(nil) { return all.mine }
        func intro(_ cached: CachedTelegramBusinessIntro) -> TelegramBusinessIntro { if case let .known(intro?) = cached { intro } else { .init(title: "", text: "", stickerFile: nil) } }
        let fields = Versions<TelegramBusinessIntro>(mine: intro(all.mine), seen: intro(all.seen), now: intro(all.now))
        let title = fields.kept(\.title), text = fields.kept(\.text)
        let sticker = fields.mine.stickerFile?.fileId == fields.seen.stickerFile?.fileId ? fields.now.stickerFile : fields.mine.stickerFile
        return .known(title.isEmpty && text.isEmpty && sticker == nil ? nil : .init(title: title, text: text, stickerFile: sticker))
    }

    static let categories: [(name: String, flag: Recipients.Categories)] = [("existingChats", .existingChats), ("newChats", .newChats), ("contacts", .contacts), ("nonContacts", .nonContacts)]

    static func record(_ value: Value) -> LoomRecord? { if case let .record(record) = value { record } else { nil } }
    static func names(_ flags: Recipients.Categories) -> [Value] { categories.compactMap { flags.contains($0.flag) ? .string($0.name) : nil } }
    static func ids<Ids: Sequence>(_ ids: Ids) -> [Value] where Ids.Element == EnginePeer.Id { ids.sorted().map { .string("\($0.toInt64())") } }
    static func peers(_ value: Value?) -> Set<EnginePeer.Id> { Set((value?.asList ?? []).compactMap { Int64($0.text).map(EnginePeer.Id.init) }) }
    static func flags(_ value: Value?) -> Recipients.Categories { Recipients.Categories((value?.asList ?? []).compactMap { name in categories.first { $0.name == name.text }?.flag }) }
    static func recipients(_ draft: LoomRecord) -> Recipients {
        Recipients(categories: flags(draft["categories"] ?? draft["ids"]), additionalPeers: peers(draft["peers"] ?? draft["ids"]), excludePeers: peers(draft["excluded"]), exclude: draft["exclude"]?.isTruthy ?? true)
    }

    static func hours(_ hours: TelegramBusinessHours?) -> Value {
        ["enabled": .bool(hours != nil), "timezone": .string(hours?.timezoneId ?? ""), "intervals": .list((hours?.weeklyTimeIntervals ?? []).map { [.int($0.startMinute), .int($0.endMinute)] })]
    }
    static func hours(_ schedule: LoomRecord) -> TelegramBusinessHours? {
        guard let timezone = schedule["timezone"]?.asString, let items = schedule["intervals"]?.asList else { return nil }
        let pairs = items.compactMap { $0.asList?.compactMap(\.asInt) }.filter { $0.count == 2 }
        return TelegramBusinessHours(timezoneId: timezone, weeklyTimeIntervals: pairs.map { .init(startMinute: $0[0], endMinute: $0[1]) })
    }
    static func location(_ location: TelegramBusinessLocation?) -> Value {
        ["enabled": .bool(location != nil), "address": .string(location?.address ?? ""), "lat": location?.coordinates.map { .double($0.latitude) } ?? .null, "lon": location?.coordinates.map { .double($0.longitude) } ?? .null]
    }
    static func link(_ link: TelegramBusinessChatLinks.Link) -> Value {
        let length = link.message.length, attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: link.entities))
        let entities = ChatTextInputState(inputText: link.message, selectionRange: length ..< length, attributes: attributes).messageTextEntities()
        return ["link": .string(link.url), "name": .string(link.title ?? ""), "text": .string(link.message), "entities": LoomInputRichText.displayRecords(entities), "clicks": .int(Int(link.viewCount))]
    }
    static func shortcut(_ item: ShortcutMessageList.Item, _ context: any AccountContextProtocol) -> LoomRecord {
        ["id": item.id.map { .int(Int($0)) } ?? .null, "shortcut": .string(item.shortcut), "preview": chatListPreviewText(context: context, for: item.topMessage._asMessage()).loomModel(), "total": .int(item.totalCount)]
    }
    static func bot(_ peer: EnginePeer) -> Value {
        let business = (peer._asPeer() as? TelegramUser)?.botInfo?.flags.contains(.isBusiness) ?? true
        return ["id": .string("\(peer.id.toInt64())"), "title": .string(peer._asPeer().displayTitle), "username": .string(peer.addressName ?? ""), "avatar": .string(LoomPeerAvatars.name(peer.id)), "business": .bool(business)]
    }
    static func connected(_ bot: TelegramAccountConnectedBot) -> Value {
        let recipients = bot.recipients
        return ["bot": .string("\(bot.id.toInt64())"), "exclude": .bool(recipients.exclude), "categories": .list(names(recipients.categories)), "peers": .list(ids(recipients.additionalPeers)),
                "excludePeers": .list(ids(recipients.excludePeers)), "rightsMask": .int(Int(bot.rights.rawValue))]
    }
    static func connectedBot(_ config: LoomRecord) -> TelegramAccountConnectedBot? {
        config["bot"].flatMap { Int64($0.text) }.map { .init(id: EnginePeer.Id($0), recipients: recipients(config), rights: TelegramBusinessBotRights(rawValue: Int32(clamping: config["rights"]?.asInt ?? 0))) }
    }
    private static func saved(_ shortcutId: Int32, _ recipients: Recipients) -> LoomRecord {
        ["shortcutId": .int(Int(shortcutId)), "exclude": .bool(recipients.exclude), "ids": .list(names(recipients.categories) + ids(recipients.additionalPeers))]
    }
    static func away(_ message: TelegramBusinessAwayMessage) -> Value {
        let schedule: LoomRecord = switch message.schedule {
        case .always: ["schedule": "always"]
        case .outsideWorkingHours: ["schedule": "outside"]
        case let .custom(start, end): ["schedule": "custom", "start": .int(Int(start)), "end": .int(Int(end))]
        }
        return .record(saved(message.shortcutId, message.recipients).merging(schedule).merging(["offline": .bool(message.sendWhenOffline)]))
    }
    static func away(_ draft: LoomRecord) -> TelegramBusinessAwayMessage? {
        func number(_ key: String) -> Int32? { draft[key]?.asInt.flatMap(Int32.init(exactly:)) }
        let schedule: TelegramBusinessAwayMessage.Schedule
        switch (draft["schedule"]?.text, number("start"), number("end")) {
        case ("always", _, _): schedule = .always
        case ("outside", _, _): schedule = .outsideWorkingHours
        case let ("custom", start?, end?): schedule = .custom(beginTimestamp: start, endTimestamp: end)
        default: return nil
        }
        return number("shortcutId").map { .init(shortcutId: $0, recipients: recipients(draft), schedule: schedule, sendWhenOffline: draft["offline"]?.isTruthy == true) }
    }
    static func greeting(_ message: TelegramBusinessGreetingMessage) -> Value {
        .record(saved(message.shortcutId, message.recipients).merging(["period": .int(message.inactivityDays)]))
    }
    static func greeting(_ draft: LoomRecord) -> TelegramBusinessGreetingMessage? {
        guard let id = draft["shortcutId"]?.asInt.flatMap(Int32.init(exactly:)), let period = draft["period"]?.asInt else { return nil }
        return .init(shortcutId: id, recipients: recipients(draft), inactivityDays: period)
    }
}
