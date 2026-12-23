import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientEditing {
    struct Limits {
        var plain: EngineConfiguration.UserLimits
        var premium: EngineConfiguration.UserLimits
    }

    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let profiles: ClientProfiles
    private let birthdayRule: Signal<SelectivePrivacySettings?, NoError>
    private var usernames: [PeerId: [TelegramPeerUsername]] = [:]
    private var limit = 0

    init(_ account: Account, engine: TelegramEngine, labels: ClientLabels, avatars: ClientAvatars, profiles: ClientProfiles, birthdayRule: Signal<SelectivePrivacySettings?, NoError>) {
        (self.account, self.engine, self.labels, self.avatars, self.profiles, self.birthdayRule) = (account, engine, labels, avatars, profiles, birthdayRule)
    }

    private func domain(_ id: PeerId) -> AddressNameDomain { id == account.peerId ? .account : .peer(id) }

    private func view(_ id: PeerId) -> Signal<PeerView, NoError> { account.viewTracker.peerView(id, updateData: true) |> deliverOnMainQueue }

    private var limits: Signal<Limits, NoError> {
        combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false)), engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true))) |> map { Limits(plain: $0, premium: $1) }
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case .me:
            return view(account.peerId) |> map { [account] view in
                let user = peerViewMainPeer(view) as? TelegramUser
                return ["id": .string(String(account.peerId.toInt64())), "phone": user?.phone.map { .string($0) } ?? .null, "premium": .bool(user?.isPremium == true)]
            }
        case .profile:
            return combineLatest(queue: .mainQueue(), view(account.peerId), birthdayRule, limits) |> map { [weak self, avatars] view, rule, limits in
                self?.limit = Int(limits.plain.maxAboutLength)
                return (peerViewMainPeer(view) as? TelegramUser).map { Self.profile($0, view.cachedData as? CachedUserData, avatar: avatars.name($0), birthdayRule: rule, limits) } ?? .null
            }
        case let .chat(id):
            return Int64(id).map { view(PeerId($0)) |> map { ["id": .string(id), "about": .string(($0.cachedData as? CachedGroupData)?.about ?? ($0.cachedData as? CachedChannelData)?.about ?? "")] } }
        case let .usernames(id):
            guard let id = Int64(id).map({ PeerId($0) }) else { return nil }
            return view(id) |> map { [weak self] view in
                guard let peer = peerViewMainPeer(view) else { return .null }
                self?.usernames[id] = peer.usernames
                return ["username": peer.addressName.map { .string($0) } ?? .null, "items": Self.names(peer)]
            }
        case let .checkUsername(name): return name.map { name in .single(["username": .string(name)]) |> then(check(name, .account)) } ?? .single(.null)
        case let .checkPublicName(name, id): return name.isEmpty ? .single(.null) : id.flatMap { Int64($0) }.map { check(name, .peer(PeerId($0))) }
        case let .visibility(id):
            guard let id = Int64(id).map({ PeerId($0) }) else { return nil }
            let published: Signal<[Peer]?, NoError> = .single(nil) |> then(profiles.published() |> map(Optional.init))
            return combineLatest(queue: .mainQueue(), view(id), published, engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)), limits) |> map { [labels] view, published, own, limits in
                Self.visibility(view, published: published.map { $0.map { ($0, labels.title($0)) } }, premium: own?.isPremium == true, limits)
            }
        default: return nil
        }
    }

    private func check(_ name: String, _ domain: AddressNameDomain) -> Signal<Value, NoError> { profiles.check(name, domain) |> map { Self.check($0, name) } }

    func write(_ fields: LoomWriteRequest.Fields) -> Signal<Value, ClientFailure>? {
        func answer(_ change: Signal<Never, ClientFailure>, _ value: Value = .null) -> Signal<Value, ClientFailure> { change |> map { _ in .null } |> then(.single(value)) }
        func peer(_ id: String) -> PeerId { PeerId(Int64(id) ?? 0) }
        switch fields {
        case let .updateProfile(first, last, about): return answer(profiles.setProfile(first: first, last: last, about: about))
        case let .setBirthday(date): return answer(profiles.setBirthday(date.map { TelegramBirthday(picked: $0) }))
        case let .setUsernameActive(id, name, active): return answer(profiles.setActive(name, active, domain(peer(id))))
        case let .reorderUsernames(id, names):
            let known = usernames[peer(id)] ?? [], ordered = names.compactMap { name in known.first { $0.username == name } }
            return ordered.count == names.count && names.count == known.count ? answer(profiles.reorder(ordered, domain(peer(id)))) : .fail(.text("UnknownError"))
        case let .setVisibility(id, settings): return answer(change(peer(id), settings))
        case let .revokePublicName(id): return answer(profiles.setName(nil, domain(peer(id))), true)
        case let .revokeInviteLink(id, link) where link.isEmpty: return answer(profiles.revokeLink(peer(id)))
        default: return nil
        }
    }

    private func change(_ id: PeerId, _ settings: LoomRecord) -> Signal<Never, ClientFailure> {
        func flag(_ name: String) -> Bool? { settings[name].flatMap { $0 == .null ? nil : $0.isTruthy } }
        let access = ClientAccess(forwarding: flag("forwarding"), joinToSend: settings["joinToSend"]?.asString.map { $0 == "members" }, approve: flag("approve"))
        let named = settings["address"]?.asString.map { profiles.setName($0.isEmpty ? nil : $0, .peer(id)) } ?? .complete()
        return named |> then(profiles.setAccess(id, access))
    }

    func save(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure> { profiles.setInfo(id, title: title, about: about) }

    func setUsername(_ name: String?) -> Signal<Never, ClientFailure> { profiles.setName(name, .account) }

    var birthday: Signal<TelegramBirthday?, NoError> { view(account.peerId) |> map { ($0.cachedData as? CachedUserData)?.birthday } }

    var aboutLimit: String { labels.text("Premium.Limit.About.Info", String(limit), String(limit * 2)).replacingOccurrences(of: "**", with: "") }

    static func names(_ peer: Peer) -> Value {
        .list(peer.usernames.map { ["username": .string($0.username), "active": .bool($0.flags.contains(.isActive)), "editable": .bool($0.flags.contains(.isEditable))] })
    }

    static func profile(_ user: TelegramUser, _ cached: CachedUserData?, avatar: String, birthdayRule: SelectivePrivacySettings?, _ limits: Limits) -> Value {
        func text(_ value: String?) -> Value { value.map { .string($0) } ?? .null }
        let birthday = cached?.birthday.map { ["day": .int(Int($0.day)), "month": .int(Int($0.month)), "year": $0.year.map { .int(Int($0)) } ?? .null] as Value } ?? .null
        let known: Value = cached.map { ["about": text($0.about), "birthday": birthday, "businessHoursTimeZoneId": .null, "businessLocationAddress": .null] } ?? .null
        let rule = birthdayRule.map { ["everybody": "enableEveryone", "contacts": "enableContacts", "nobody": "disableEveryone"][ClientRule($0).mode] ?? "" }
        return ["firstName": text(user.firstName), "lastName": text(user.lastName), "cachedProfile": known, "defaultAboutLimit": .int(Int(limits.plain.maxAboutLength)), "premiumAboutLimit": .int(Int(limits.premium.maxAboutLength)),
                "premium": .bool(user.isPremium), "birthdayPrivacy": text(rule), "username": text(user.addressName), "usernames": .list(user.usernames.map { ["username": .string($0.username), "isActive": .bool($0.isActive)] }),
                "phone": text(user.phone), "channel": .null, "avatar": .string(avatar), "nameColors": [], "uploadProgress": .null, "uploadStage": .null, "uploadImage": .null]
    }

    static func check(_ status: AddressNameValidationStatus, _ name: String) -> Value {
        switch status {
        case .checking: return ["username": .string(name), "kind": "checking"]
        case let .invalidFormat(error):
            let format: String
            switch error {
            case .startsWithUnderscore: format = "underscoreStart"
            case .endsWithUnderscore: format = "underscoreEnd"
            case .startsWithDigit: format = "digitStart"
            case .tooShort: format = "tooShort"
            case .invalidCharacters: format = "invalidCharacters"
            }
            return ["username": .string(name), "kind": "invalidFormat", "format": .string(format)]
        case let .availability(answer):
            let availability: String
            switch answer {
            case .available: availability = "available"
            case .invalid: availability = "invalid"
            case .taken: availability = "taken"
            case .purchaseAvailable: availability = "purchaseAvailable"
            }
            return ["username": .string(name), "kind": "availability", "availability": .string(availability)]
        }
    }

    static func visibility(_ view: PeerView, published: [(peer: Peer, title: String)]?, premium: Bool, _ limits: Limits) -> Value {
        guard let channel = peerViewMainPeer(view) as? TelegramChannel else { return ["ready": .bool(peerViewMainPeer(view) != nil), "kind": "none", "usernames": [], "joined": []] }
        let cached = view.cachedData as? CachedChannelData
        var kind = "supergroup", discussion = false
        if case .broadcast = channel.info { kind = "broadcast" }
        if case .known(.some)? = cached?.linkedDiscussionPeerId { discussion = true }
        let admined: Value = published.map { .list($0.map { item in
            ["id": .string(String(item.peer.id.toInt64())), "title": .string(item.title), "username": item.peer.addressName.map { .string($0) } ?? .null, "created": .int(Int((item.peer as? TelegramChannel)?.creationDate ?? 0))]
        }) } ?? .null
        return ["ready": true, "kind": .string(kind), "addressName": channel.addressName.map { .string($0) } ?? .null, "prefix": "https://t.me/", "displayPrefix": "t.me/", "link": cached?.exportedInvitation?.link.map { ["url": .string($0), "joined": 0] } ?? .null,
                "joined": [], "isNew": true, "canOpenLink": false, "admined": admined, "adminedCount": published.map { .int($0.count) } ?? .null, "isPremium": .bool(premium), "premiumIsBlocked": true,
                "freeLimit": .int(Int(limits.plain.maxPublicLinksCount)), "premiumLimit": .int(Int(limits.premium.maxPublicLinksCount)), "usernames": names(channel), "discussion": .bool(discussion),
                "joinToSend": .bool(channel.flags.contains(.joinToSend)), "requestToJoin": .bool(channel.flags.contains(.requestToJoin)), "copyProtected": .bool(channel.flags.contains(.copyProtectionEnabled))]
    }
}

extension ClientPages {
    private static let editors: Set<String> = ["settings.editAccountInfo", "settings.username", "channel.visibility", "client.peer.edit"]

    func edit(_ peer: Peer) {
        guard peer.id != account.account.peerId else { return editProfile() }
        let isChannel = labels.kind(peer) == "channel", editsLink = ClientRights(peer, account: account.account.peerId).editsLink
        openEditor("client.peer.edit", ["peerId": .string(String(peer.id.toInt64())), "channel": .bool(isChannel), "link": .bool(editsLink), "barTitle": .string(isChannel ? "PeerInfo.EditChannelTitle" : "PeerInfo.EditGroupTitle")])
    }

    func editProfile() { openEditor("settings.editAccountInfo") }

    func showPhone() { if let screen = make("settings.phone.intro") { show(screen, size: CGSize(width: 350, height: 360)) } }

    func pickBirthday(_ call: LoomCall) {
        let _ = (account.editing.birthday |> take(1) |> deliverOnMainQueue).start(next: { [weak self] birthday in
            let now = Date(), date = birthday?.start ?? now
            let state: [String: Value] = ["initialDate": .int(Int(date.timeIntervalSince1970)), "now": .int(Int(now.timeIntervalSince1970)), "lowYear": 1900, "canBeNoYear": true, "height": 310]
            self?.pickDate(state, title: "EditAccount.BirthdayLabel", height: 310, cancelled: { call.send("birthdayClosed", [false]) }) { picked in
                call.send("birthdayClosed", [false])
                if picked.asInt != nil { call.send("birthdayPicked", [picked]) }
            }
        })
    }

    private func openEditor(_ id: String, _ state: [String: Value] = [:]) {
        guard Self.editors.contains(id) else { return unavailable() }
        if let screen = make(id, state, extend: { [weak self] in
            self?.connect($0)
            if id == "channel.visibility" { self?.connectInvite($0) }
        }) { push(id, screen) }
    }

    private func connect(_ libraries: LoomLibraries) {
        for name in ["ui.open", "ui.push"] {
            libraries.implementAction(name) { [weak self] arguments, _ in
                let state = arguments.count > 1 ? arguments[1].fields : nil
                self?.openEditor(arguments.first?.asString ?? "", state?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:])
            }
        }
        libraries.implementAction("ui.done") { [weak self] _, call in self?.close(call.origin as? Screen) }
        libraries.implementAction("ui.modal") { [weak self] arguments, _ in
            switch arguments.first?.asString {
            case "settings.logout": self?.section("headerLogout")
            case "settings.phone.intro": self?.showPhone()
            default: self?.unavailable()
            }
        }
        libraries.implementAction("ui.share") { [weak self] _, _ in self?.unavailable() }
        libraries.implementAsync("ui.request") { [weak self] arguments, call in self?.answer(arguments.first?.asList ?? [], call) }
    }

    private func answer(_ command: [Value], _ call: LoomCall) {
        switch command.first?.asString {
        case "save" where command.count == 4:
            let saving = account.editing.save(PeerId(command[1].asString.flatMap { Int64($0) } ?? 0), title: command[2].asString, about: command[3].asString)
            let _ = (saving |> deliverOnMainQueue).start(error: { _ in call.fail("generic") }, completed: { call.reply() })
        case "saved":
            call.reply()
            close(call.origin as? Screen)
        default: call.reply()
        }
    }
}
