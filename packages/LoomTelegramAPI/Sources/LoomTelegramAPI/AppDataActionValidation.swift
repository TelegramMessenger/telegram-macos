import Foundation
import LoomCore

extension LoomAppDataAction: AppDataOperation {
    func canonicalize(_ args: [Value]) -> [Value]? {
        switch validation(args) {
        case .identity: return args
        case .moderate(let rawSelection):
            guard case let .record(selection) = rawSelection,
                  let mask = selection["bans"]?.asInt, Int32(exactly: mask) != nil else { return nil }
            for key in ["delete", "spam", "community", "banFully"] {
                guard case .bool? = selection[key] else { return nil }
            }
            for key in ["ban", "history", "reactions", "creatorIds"] {
                guard let ids = selection[key], LoomAppData.peerIds(ids, limit: LoomAppData.maxPeerList) != nil else { return nil }
            }
            return args
        case .playMedia: return args.isEmpty ? [] : Self.fetchSharedMedia.normalized(args)
        case .locationFocus(let rawTarget, let rawSpan, let rawAnimated):
            guard let span = rawSpan.asDouble, span.isFinite, span > 0, case let .bool(animated) = rawAnimated else { return nil }
            if rawTarget.asString == "user" { return [.string("user"), .double(span), .bool(animated)] }
            guard let coord = LoomAppData.coordinate(rawTarget) else { return nil }
            return [coord, .double(span), .bool(animated)]
        case .resaleCollections(let rawIds):
            guard let ids = rawIds.asList, !ids.isEmpty, ids.count <= 4096,
                  ids.allSatisfy({ ["ton", "stars", "fragment"].contains($0.text) }) else { return nil }
            return args
        case .walletAnswer(let rawId, _, let rawChoice):
            guard case .int = rawId else { return nil }
            switch rawChoice {
            case .null, .bool, .string: return args
            default: return nil
            }
        case .setStarRefProgram(let rawId, let rawCommission, let rawMonths):
            guard let peer = LoomAppData.peerId(rawId) else { return nil }
            if rawCommission == .null { return [.string(peer), .null, .null] }
            guard let commission = LoomAppData.integer(rawCommission), (1...999).contains(commission) else { return nil }
            let months = rawMonths == .null ? nil : LoomAppData.integer(rawMonths)
            guard rawMonths == .null || months.map({ (1...1200).contains($0) }) == true else { return nil }
            return [.string(peer), .int(commission), months.map(Value.int) ?? .null]
        case .updateChecklist(_, _, let rawAppend, let rawDraft):
            guard let key = LoomAppDataRead.message.normalized(Array(args.prefix(2))), case .bool = rawAppend,
                  case let .record(draft) = rawDraft, case let .string(title)? = draft["title"], !title.isEmpty,
                  case .bool? = draft["othersCanComplete"], case .bool? = draft["othersCanAdd"],
                  let tasks = draft["tasks"]?.asList, !tasks.isEmpty,
                  draft["collection"] == nil || draft["collection"] == .null || ["history", "scheduled", "quickReply"].contains(draft["collection"]?.text ?? ""),
                  tasks.allSatisfy({ task in
                      guard case let .record(item) = task, case let .string(text)? = item["text"], !text.isEmpty else { return false }
                      return item["taskId"] == nil || item["taskId"] == .null || item["taskId"]?.asInt.flatMap(Int32.init(exactly:)) != nil
                  }) else { return nil }
            return key + [rawAppend, rawDraft]
        case .rewritePoll(let rawSession, let rawEvent, let rawDraft):
            guard LoomAppDataRead.pollPreset.normalized([rawSession]) != nil,
                  rawEvent.asString == (self == .sendPoll ? "sent" : "rewriteFinished"),
                  case let .record(draft) = rawDraft, case .string? = draft["question"],
                  case let .list(options)? = draft["options"], !options.isEmpty,
                  options.allSatisfy({ LoomAppDataAction.addPollOption.normalized([rawSession, $0]) != nil }) else { return nil }
            return args
        case .addPollOption(let rawSession, let rawOption):
            guard LoomAppDataRead.pollPreset.normalized([rawSession]) != nil,
                  case let .record(option) = rawOption, let id = option["id"]?.asString, !id.isEmpty,
                  case .string? = option["text"] else { return nil }
            return args
        case .savePostPreferences(let rawSession, let rawEvent, let rawPrivacy, let rawCaption, let rawEntities, let rawPeriod, let rawAlbums):
            let posting = self == .postStory
            guard args.count == (posting ? 7 : 2), LoomAppDataRead.viewerStats.normalized([rawSession]) != nil,
                  case let .record(fields) = (posting ? rawPrivacy : rawEvent),
                  let sender = fields["sendAs"], sender == .string("") || LoomAppData.peerId(sender) != nil,
                  ["everyone", "contacts", "friends", "selected"].contains(fields["selected"]?.asString ?? ""),
                  case .bool? = fields["screenshots"], case .bool? = fields["pin"],
                  let groups = fields["audiences"], case let .record(lists) = groups, lists.count == 4,
                  LoomAppDataRead.audienceNames.normalized([rawSession, groups]) != nil else { return nil }
            if posting {
                guard rawEvent == .string("submitted"), case .string = rawCaption, case .list = rawEntities,
                      case let .int(period) = rawPeriod, (1...168).contains(period),
                      let albums = rawAlbums.asList, albums.allSatisfy({ Int64($0.text) != nil }) else { return nil }
            }
            return args
        case .submitAlbumStories(let rawSource, let rawEvent, let rawAdd, let rawRemove):
            guard LoomAppDataRead.albumStories.normalized([rawSource]) != nil,
                  let event = LoomAppData.text(rawEvent, limit: 128), !event.isEmpty,
                  let add = rawAdd.asList, let remove = rawRemove.asList else { return nil }
            var seen = Set<String>()
            guard (add + remove).allSatisfy({ item in
                guard let id = LoomAppData.text(item, limit: 128), !id.isEmpty else { return false }
                return seen.insert(id).inserted
            }) else { return nil }
            return args
        case .movePinned(let rawFrom, let rawTo):
            guard let from = rawFrom.asInt, let to = rawTo.asInt, from >= 0, to >= 0, from != to else { return nil }
            return [.int(from), .int(to)]
        case .editSticker(let rawEvent, let rawId, let rawOperation, let rawFile):
            guard let event = LoomAppData.text(rawEvent, limit: 128), !event.isEmpty, LoomAppData.collectionId(rawId) != nil,
                  rawOperation == "replace" ? LoomAppData.collectionId(rawFile) != nil :
                      (rawOperation == "existing" || rawOperation == "create") && rawFile == "" else { return nil }
            return args
        case .setQuickReaction(let rawReaction):
            guard let value = LoomAppData.reaction(rawReaction), value != .record(["stars": .bool(true)]) else { return nil }
            return [value]
        case .reorderFolders(let rawFrom, let rawTo):
            guard case let .int(from) = rawFrom, case let .int(to) = rawTo, from >= 0, to >= 0, from != to else { return nil }
            return args
        case .filterInventory(let rawFilter):
            guard case let .record(fields) = rawFilter else { return nil }
            let kinds = ["unlimited", "limitedNonUpgradable", "limitedUpgradable", "unique"]
            let visibility = ["displayed", "hidden"]
            guard (kinds + visibility).allSatisfy({ if case .bool? = fields[$0] { return true }; return false }),
                  [kinds, visibility].allSatisfy({ group in group.contains { fields[$0] == .bool(true) } }) else { return nil }
            return args
        case .colorBoost(_, let rawLevel):
            if args.isEmpty { return [.null, 0] }
            guard args.count == 2, let level = rawLevel.asInt, Int32(exactly: level) != nil else { return nil }
            return args
        case .checkProxy(let rawEvent, _, _, _, _, _):
            guard let event = rawEvent.asString, !event.isEmpty, event.utf8.count <= 128 else { return nil }
            return LoomProxyFields(args.dropFirst()) != nil ? args : nil
        case .copyProxyLink: return LoomProxyFields(ArraySlice(args)) != nil ? args : nil
        case .savePrivacyRule(let rawSelection):
            guard case let .record(fields) = rawSelection, let mode = fields["setting"], Self.selectPrivacyMode.normalized([mode]) != nil else { return nil }
            if let p2p = fields["p2p"], p2p != .null, Self.selectPrivacyMode.normalized([p2p]) == nil { return nil }
            return args
        case .storageUsageClearAll(let rawIds, let rawAll):
            guard case let .list(rawIds) = rawIds, rawIds.count <= 16, case let .bool(all) = rawAll else { return nil }
            let ids = rawIds.compactMap(\.asString)
            guard ids.count == rawIds.count, ids.allSatisfy(["photos", "videos", "files", "music", "other", "stickers", "avatars", "misc", "stories"].contains) else { return nil }
            return [.list(ids.map(Value.string)), .bool(all)]
        case .setNightHours:
            guard args.contains(where: { $0 != .null }),
                  args.allSatisfy({ $0 == .null || (0..<24).contains(LoomAppData.integer($0) ?? -1) }) else { return nil }
            return args.map { LoomAppData.integer($0).map(Value.int) ?? .null }
        case .audioPlaylistControl(let rawCommand, let rawReveal):
            guard let cmd = rawCommand.asString else { return nil }
            switch cmd {
            case "previous", "next", "playPause", "order", "shuffle", "repeat":
                guard case .bool = rawReveal else { return nil }
                return [.string(cmd), rawReveal]
            case "track":
                guard let id = LoomAppData.text(rawReveal, limit: 256), !id.isEmpty else { return nil }
                return [.string(cmd), .string(id)]
            case "volume":
                guard let v = rawReveal.asDouble, v.isFinite else { return nil }
                return [.string(cmd), .double(v)]
            default: return nil
            }
        case .setMessagePrivacy(let rawSelection):
            if rawSelection == .null { return args }
            guard case let .record(rule) = rawSelection, let mode = rule["mode"]?.asString,
                  let price = rule["price"].flatMap(LoomAppData.integer), let nanos = rule["nanos"].flatMap(LoomAppData.integer) else { return nil }
            if mode == "paid" { return (1...Int(Int32.max)).contains(price) && (0..<1_000_000_000).contains(nanos) ? [["mode": "paid", "price": .int(price), "nanos": .int(nanos)]] : nil }
            return ["everyone", "contacts"].contains(mode) && price == 0 && nanos == 0 ? args : nil
        case .setStorageExceptionTimeout(let rawId, let rawSeconds):
            guard let id = LoomAppData.peerId(rawId), let seconds = LoomAppData.integer(rawSeconds), seconds > 0 else { return nil }
            return [.string(id), .int(min(seconds, Int(Int32.max)))]
        case .approveWalletRequest(let rawNotices):
            guard case let .record(notices) = rawNotices,
                  Set(notices.keys).isSubset(of: ["connected", "connectedTitle", "failed"]),
                  notices["failed"]?.asString != nil, notices["connectedTitle"]?.asString != nil,
                  notices["connected"]?.asString != nil || notices["connected"]?.isNull != false else { return nil }
            return args
        case .disableLockdown:
            guard case let .record(prompt)? = args.first else { return nil }
            let texts = ["title", "text", "ok"].compactMap { prompt[$0].flatMap { LoomAppData.text($0, limit: 1024) } }
            guard texts.count == 3 else { return nil }
            return texts.map(Value.string)
        case .setSpeechSelection(let rawAutoDetect, let rawLanguages):
            guard case let .list(items) = rawLanguages, items.count <= 512 else { return nil }
            return [rawAutoDetect, .list(items.compactMap { LoomAppData.languageCode($0).map(Value.string) })]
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
            guard let address = LoomAppData.text(rawAddress, limit: 256) else { return nil }
            if rawLat == .null && rawLon == .null { return [.string(address), .null, .null] }
            guard let lat = rawLat.asDouble, let lon = rawLon.asDouble, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
            return [.string(address), .double(lat), .double(lon)]
        }
    }
}
