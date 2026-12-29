import Foundation
import LoomCore

extension LoomAppDataWrite: AppDataOperation {
    func canonicalize(_ args: [Value]) -> [Value]? {
        switch validation(args) {
        case .identity: return args
        case .setChatbot(let rawConfig):
            if rawConfig == .null { return [.null] }
            guard case let .record(fields) = rawConfig, let bot = fields["bot"].flatMap(LoomAppData.peerId),
                  let peers = LoomAppData.peerIds(fields["peers"] ?? .list([]), limit: 500), let excluded = LoomAppData.peerIds(fields["excluded"] ?? .list([]), limit: 500),
                  let categories = LoomAppData.businessCategories(fields["categories"] ?? .list([])),
                  let rights = LoomAppData.integer(fields["rights"] ?? .int(0)), (0...Int(Int32.max)).contains(rights) else { return nil }
            return [.record(["bot": .string(bot), "exclude": .bool(fields["exclude"]?.isTruthy ?? true), "categories": .list(categories.map(Value.string)),
                             "peers": .list(peers.map(Value.string)), "excluded": .list(excluded.map(Value.string)), "rights": .int(rights)])]
        case .setBusinessMessage(let rawKind, let rawDraft):
            guard let kind = LoomAppData.businessMessageKind(rawKind) else { return nil }
            if rawDraft == .null { return [.string(kind), .null] }
            guard case let .record(fields) = rawDraft, let shortcutId = fields["shortcutId"].flatMap(LoomAppData.integer), (1...Int(Int32.max)).contains(shortcutId),
                  let ids = LoomAppData.businessRecipients(fields["ids"] ?? .list([])) else { return nil }
            var draft: LoomRecord = ["shortcutId": .int(shortcutId), "exclude": .bool(fields["exclude"]?.isTruthy ?? true), "ids": ids]
            if kind == "away" {
                guard let schedule = fields["schedule"]?.asString, ["always", "outside", "custom"].contains(schedule) else { return nil }
                draft["schedule"] = .string(schedule)
                draft["offline"] = .bool(fields["offline"]?.isTruthy == true)
                if schedule == "custom" {
                    guard let start = fields["start"].flatMap(LoomAppData.integer), let end = fields["end"].flatMap(LoomAppData.integer),
                          (0...Int(Int32.max)).contains(start), (0...Int(Int32.max)).contains(end) else { return nil }
                    draft["start"] = .int(start)
                    draft["end"] = .int(end)
                }
            } else {
                guard let period = fields["period"].flatMap(LoomAppData.integer), [7, 14, 21, 28].contains(period) else { return nil }
                draft["period"] = .int(period)
            }
            return [.string(kind), .record(draft)]
        case .setBusinessLocation(let rawAddress, let rawLat, let rawLon):
            guard let address = LoomAppData.text(rawAddress, limit: 1024) else { return nil }
            if rawLat == .null && rawLon == .null { return [.string(address), .null, .null] }
            guard let lat = rawLat.asDouble, let lon = rawLon.asDouble, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
            return [.string(address), .double(lat), .double(lon)]
        case .addContact(let rawPeerId, let rawFirstName, let rawLastName, let rawPhone, let rawNote, let rawSharePhone, let rawNoteEntities):
            guard args.count >= 6, let peer = LoomAppData.peerId(rawPeerId),
                  let firstName = LoomAppData.text(rawFirstName, limit: 256), let lastName = LoomAppData.text(rawLastName, limit: 256),
                  let phone = LoomAppData.text(rawPhone, limit: 64), let note = LoomAppData.text(rawNote, limit: 4096),
                  !(firstName.isEmpty && lastName.isEmpty),
                  let entities = LoomAppData.entities(args.count > 6 ? rawNoteEntities : .null) else { return nil }
            return [.string(peer), .string(firstName), .string(lastName), .string(phone), .string(note), .bool(rawSharePhone.isTruthy), entities]
        case .importContact:
            guard case let .record(request)? = args.first,
                  let firstName = LoomAppData.text(request["firstName"] ?? .null, limit: 256),
                  let lastName = LoomAppData.text(request["lastName"] ?? .null, limit: 256),
                  let phone = LoomAppData.text(request["phone"] ?? .null, limit: 64), !phone.isEmpty,
                  let note = LoomAppData.text(request["note"] ?? .null, limit: 4096),
                  !(firstName.isEmpty && lastName.isEmpty),
                  let entities = LoomAppData.entities(request["noteEntities"] ?? .null) else { return nil }
            return [.string(firstName), .string(lastName), .string(phone), .string(note), entities]
        case .validatePayment(let rawRequest):
            guard case let .record(request) = rawRequest, case let .int(id)? = request["id"], id > 0,
                  case .bool? = request["saveInfo"], case let .record(info)? = request["info"], info.count <= 9,
                  info.values.allSatisfy({ LoomAppData.text($0, limit: 4096) != nil }) else { return nil }
            return args
        case .tokenize(let rawCard):
            guard case let .record(card) = rawCard, card.count <= 7,
                  ["number", "month", "year", "cvc"].allSatisfy({ key in
                      guard case let .string(value)? = card[key] else { return false }
                      return !value.isEmpty && value.utf8.count <= 32 && value.utf8.allSatisfy { (48...57).contains($0) }
                  }), card.values.allSatisfy({ LoomAppData.text($0, limit: 4096) != nil }) else { return nil }
            return args
        case .createGroup(let rawTitle, let rawIds, let rawTtl, let rawUsername, let rawForum, let rawSupergroup):
            guard let title = LoomAppData.text(rawTitle, limit: 1024), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let members = LoomAppData.peerIds(rawIds, limit: 1000),
                  let username = LoomAppData.text(rawUsername, limit: 64), case let .bool(forum) = rawForum, case let .bool(large) = rawSupergroup,
                  large || (!forum && username.isEmpty) else { return nil }
            var timer = Value.null
            if rawTtl != .null {
                guard let ttl = LoomAppData.integer(rawTtl), ttl >= 0, ttl <= Int32.max else { return nil }
                timer = .int(ttl)
            }
            return [.string(title), .list(members.map(Value.string)), timer, .string(username), rawForum, rawSupergroup]
        case .setSavedTagTitle(let rawReaction, let rawTitle):
            guard args.count >= 1, let reaction = LoomAppData.reaction(rawReaction) else { return nil }
            let title = args.count > 1 ? LoomAppData.text(rawTitle, limit: 256) : ""
            guard let title else { return nil }
            return [reaction, title.isEmpty ? .null : .string(title)]
        case .linkCommunity(let rawCommunityId, let rawPeerId, let rawVisible):
            guard let id = LoomAppData.peerId(rawCommunityId), let peer = LoomAppData.peerId(rawPeerId),
                  id != peer, case let .bool(visible) = rawVisible else { return nil }
            return [.string(id), .string(peer), .bool(visible)]
        case .setCommunityAdmin(let rawId, let rawMember, let rawRights, let wasAdmin):
            guard let id = LoomAppData.peerId(rawId), let member = LoomAppData.peerId(rawMember), member != id, case let .bool(existing) = wasAdmin, existing || rawRights != .null else { return nil }
            if rawRights != .null {
                let fields = ["changeInfo", "manageLinkedPeers", "banUsers", "addAdmins"]
                guard case let .record(rights) = rawRights, rights.count == fields.count, fields.allSatisfy({ key in
                    switch rights[key] {
                    case .bool?, .null?: return true
                    default: return false
                    }
                }) else { return nil }
            }
            return [.string(id), .string(member), rawRights, wasAdmin]
        case .setForum(let rawId, let rawEnabled, let rawTabs, let rawSidebar):
            guard let id = LoomAppData.peerId(rawId), case let .bool(enabled) = rawEnabled,
                  case let .bool(tabs) = rawTabs, case let .bool(sidebar) = rawSidebar,
                  enabled || !tabs, tabs || !sidebar else { return nil }
            return [.string(id), .bool(enabled), .bool(tabs), .bool(sidebar)]
        case .configureAgent(let rawProviderId, let rawKind, let rawId):
            guard let provider = LoomAppData.text(rawProviderId, limit: 512), !provider.isEmpty,
                  let id = LoomAppData.text(rawId, limit: 4096), !id.isEmpty,
                  rawKind == "model" || (rawKind == "effort" && ["fast", "medium", "expert", "ultra"].contains(id)) else { return nil }
            return args
        case .createInviteLink(let rawId, let rawSpec):
            guard let peer = LoomAppData.peerId(rawId), let spec = LoomAppData.inviteSpec(rawSpec, create: true) else { return nil }
            return [.string(peer), spec]
        case .editInviteLink(let rawId, let rawLink, let rawSpec):
            guard let peer = LoomAppData.peerId(rawId), let link = LoomAppData.inviteLink(rawLink),
                  let spec = LoomAppData.inviteSpec(rawSpec, create: false) else { return nil }
            return [.string(peer), .string(link), spec]
        case .setReactions(let rawId, let rawSettings):
            guard let id = LoomAppData.peerId(rawId), case let .record(fields) = rawSettings else { return nil }
            let allowed: Value
            if fields["allowed"] == .string("all") || fields["allowed"] == .string("empty") {
                allowed = fields["allowed"]!
            } else if case let .list(items)? = fields["allowed"], items.count <= 256 {
                let normalized = items.compactMap(LoomAppData.reaction)
                guard normalized.count == items.count else { return nil }
                allowed = .list(normalized)
            } else { return nil }
            var spec: [String: Value] = ["allowed": allowed]
            if let maxCount = fields["maxReactionCount"], maxCount != .null {
                guard let value = LoomAppData.integer(maxCount), (1...100).contains(value) else { return nil }
                spec["maxReactionCount"] = .int(value)
            }
            if let stars = fields["starsAllowed"], stars != .null {
                guard case let .bool(enabled) = stars else { return nil }
                spec["starsAllowed"] = .bool(enabled)
            }
            return [.string(id), .record(LoomRecord(spec))]
        case .createForumTopic(let rawId, let rawTitle, let rawIcon, let rawColor):
            guard (3...4).contains(args.count), let id = LoomAppData.peerId(rawId),
                  let title = LoomAppData.text(rawTitle, limit: 512), !title.isEmpty, title.utf16.count <= 128 else { return nil }
            let icon: Value
            if rawIcon == .null || rawIcon == "" { icon = .null }
            else if let raw = LoomAppData.integer(rawIcon) { icon = .string(String(raw)) }
            else { return nil }
            var normalized: [Value] = [.string(id), .string(title), icon]
            if args.count == 4, rawColor != .null {
                guard let color = LoomAppData.integer(rawColor).flatMap(Int32.init(exactly:)) else { return nil }
                normalized.append(.int(Int(color)))
            }
            return normalized
        case .editForumTopic(let rawId, let rawThreadId, let rawTitle, let rawIcon, let rawHidden):
            guard let id = LoomAppData.peerId(rawId), let thread = LoomAppData.integer(rawThreadId) else { return nil }
            let title: Value
            if rawTitle == .null { title = .null }
            else if let text = LoomAppData.text(rawTitle, limit: 512), !text.isEmpty, text.utf16.count <= 128 { title = .string(text) }
            else { return nil }
            let icon: Value
            if rawIcon == .null || rawIcon == "" { icon = rawIcon }
            else if let raw = LoomAppData.integer(rawIcon) { icon = .string(String(raw)) }
            else { return nil }
            let hidden: Value
            if rawHidden == .null { hidden = .null }
            else if case let .bool(value) = rawHidden { hidden = .bool(value) }
            else { return nil }
            return [.string(id), .string(String(thread)), title, icon, hidden]
        case .setVisibility(let rawId, let rawSettings):
            guard let id = LoomAppData.peerId(rawId), case let .record(fields) = rawSettings else { return nil }
            var spec: [String: Value] = [:]
            if let address = fields["address"], address != .null {
                guard case .string = address, let value = LoomAppData.text(address, limit: 256) else { return nil }
                spec["address"] = .string(value)
            }
            if let forwarding = fields["forwarding"], forwarding != .null {
                guard case let .bool(value) = forwarding else { return nil }
                spec["forwarding"] = .bool(value)
            }
            if let joinToSend = fields["joinToSend"], joinToSend != .null {
                guard case let .string(value) = joinToSend, value == "everyone" || value == "members" else { return nil }
                spec["joinToSend"] = .string(value)
            }
            if let approve = fields["approve"], approve != .null {
                guard case let .bool(value) = approve else { return nil }
                spec["approve"] = .bool(value)
            }
            return [.string(id), .record(LoomRecord(spec))]
        case .setStarRefProgram(let rawId, let rawCommission, let rawMonths):
            guard let peer = LoomAppData.peerId(rawId) else { return nil }
            if rawCommission == .null { return [.string(peer), .null, .null] }
            guard let commission = LoomAppData.integer(rawCommission), (1...999).contains(commission) else { return nil }
            let months = rawMonths == .null ? nil : LoomAppData.integer(rawMonths)
            guard rawMonths == .null || months.map({ (1...1200).contains($0) }) == true else { return nil }
            return [.string(peer), .int(commission), months.map(Value.int) ?? .null]
        case .buyPremium:
            guard let months = LoomAppDataRead.auction.normalized(Array(args.prefix(1))) else { return nil }
            if args.count == 1 { return months }
            guard let message = LoomAppData.giftMessage(args.dropFirst()) else { return nil }
            return months + message
        case .sendGiftOffer(let rawPeerId, let rawSlug, let rawOffer):
            guard let peer = LoomAppData.peerId(rawPeerId), let slug = LoomAppData.text(rawSlug, limit: 128), !slug.isEmpty,
                  case let .record(offer) = rawOffer, let currency = offer["currency"]?.asString, currency == "TON" || currency == "XTR",
                  let amount = offer["amount"].flatMap(LoomAppData.integer), amount > 0,
                  let duration = offer["duration"].flatMap(LoomAppData.integer), (1...Int(Int32.max)).contains(duration) else { return nil }
            var fee: Int?
            if case let .record(fields)? = offer["fee"] {
                guard let value = fields["value"].flatMap(LoomAppData.integer), value >= 0 else { return nil }
                fee = value
            }
            return [.string(peer), .string(slug), .string(currency), .int(amount), .int(duration), fee.map(Value.int) ?? .null]
        }
    }
}
