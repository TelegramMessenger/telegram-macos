import LoomCore

extension LoomAppDataAction: AppDataOperation {
    func canonicalize(_ args: [Value]) -> [Value]? {
        switch validation(args) {
        case .identity: return args
        case .moderate(let rawSelection):
            guard case let .record(selection) = rawSelection, let bans = selection["bans"] else { return nil }
            if let rights = bans.asList {
                var seen = Set<String>()
                guard rights.count <= LoomAppData.maxPeerList, rights.allSatisfy({ value in
                    guard case let .record(ban) = value, let id = ban["id"].flatMap(LoomAppData.peerId), seen.insert(id).inserted else { return false }
                    return ban["flags"]?.asInt.flatMap(Int32.init(exactly:)) != nil && ban["until"]?.asInt.flatMap(Int32.init(exactly:)) != nil
                }) else { return nil }
            } else if bans.asInt.flatMap(Int32.init(exactly:)) == nil { return nil }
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
        case .rewritePoll(let rawDraft):
            guard case let .record(draft) = rawDraft, case .string? = draft["question"],
                  case let .list(options)? = draft["options"], !options.isEmpty,
                  options.allSatisfy({ LoomAppDataAction.addPollOption.normalized([$0]) != nil }) else { return nil }
            return args
        case .addPollOption(let rawOption):
            guard case let .record(option) = rawOption, let id = option["id"]?.asString, !id.isEmpty,
                  case .string? = option["text"] else { return nil }
            return args
        case .savePostPreferences(let rawPrivacy, let rawCaption, let rawEntities, let rawPeriod, let rawAlbums):
            let posting = self == .postStory
            guard args.count == (posting ? 5 : 1), case let .record(fields) = rawPrivacy,
                  let sender = fields["sendAs"], sender == .string("") || LoomAppData.peerId(sender) != nil,
                  ["everyone", "contacts", "friends", "selected"].contains(fields["selected"]?.asString ?? ""),
                  case .bool? = fields["screenshots"], case .bool? = fields["pin"],
                  let groups = fields["audiences"], case let .record(lists) = groups, lists.count == 4,
                  LoomAppDataRead.audienceNames.normalized([groups]) != nil else { return nil }
            if posting {
                guard case .string = rawCaption, case .list = rawEntities,
                      case let .int(period) = rawPeriod, (1...168).contains(period),
                      let albums = rawAlbums.asList, albums.allSatisfy({ Int64($0.text) != nil }) else { return nil }
            }
            return args
        case .submitAlbumStories(let rawAdd, let rawRemove):
            guard let add = rawAdd.asList, let remove = rawRemove.asList else { return nil }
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
        }
    }
}
