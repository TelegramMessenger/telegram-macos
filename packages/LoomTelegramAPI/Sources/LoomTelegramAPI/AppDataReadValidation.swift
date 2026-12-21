import Foundation
import LoomCore

extension LoomAppDataRead: AppDataOperation {
    func canonicalize(_ args: [Value]) -> [Value]? {
        switch validation(args) {
        case .identity: return args
        case .composeRich(let rawRequest, let rawEdited):
            if rawRequest == .null { return args }
            guard case let .record(request) = rawRequest, let id = request["id"].flatMap(LoomAppData.integer), id > 0,
                  let prompt = request["prompt"]?.asString, !prompt.isEmpty, prompt.count <= 1024 else { return nil }
            return [["id": .int(id), "prompt": .string(prompt)], rawEdited]
        case .newsHiddenChannels(let rawRequest):
            guard case let .record(request) = rawRequest, let attempt = request["attempt"].flatMap(LoomAppData.integer),
                  let query = LoomAppData.text(request["query"] ?? .string(""), limit: 1024),
                  let offset = LoomAppData.text(request["offset"] ?? .string(""), limit: 1024) else { return nil }
            return [.record(["attempt": .int(attempt), "query": .string(query), "offset": .string(offset)])]
        case .loginWidgetEmoji(let rawCodes):
            if rawCodes == .null { return [.list([])] }
            guard let items = rawCodes.asList, items.count <= 32 else { return nil }
            let codes = items.compactMap { LoomAppData.text($0, limit: 64) }
            guard codes.count == items.count else { return nil }
            return [.list(codes.map(Value.string))]
        case .onlineCounts(let rawId, let rawMode):
            guard let mode = rawMode.asString, ["", "recent", "small"].contains(mode) else { return nil }
            if rawId == .string("") || mode.isEmpty { return [.string(""), .string("")] }
            return LoomAppData.peerId(rawId).map { [.string($0), .string(mode)] }
        case .topics(let rawRequest):
            guard case let .record(request) = rawRequest, let peer = request["peer"], let generation = request["generation"], case let .int(index) = generation, index >= 0,
                  peer == "" || LoomAppDataRead.peer.normalized([peer]) != nil else { return nil }
            return [["peer": peer, "generation": generation]]
        case .audienceNames(let rawSession, let rawAudiences):
            guard LoomAppDataRead.viewerStats.normalized([rawSession]) != nil,
                  case let .record(groups) = rawAudiences, groups.keys.allSatisfy({ ["everyone", "contacts", "friends", "selected"].contains($0) }),
                  groups.values.allSatisfy({ LoomAppData.peerIds($0, limit: 100_000) != nil }) else { return nil }
            return args
        case .limitUsage(_, let rawGroup):
            guard let kind = args.first?.asString, ["none", "pinned", "folders", "savedGifs", "favedStickers", "publicLinks"].contains(kind) else { return nil }
            let group = args.count > 1 ? LoomAppData.integer(rawGroup) ?? 0 : 0
            guard (0...Int(Int32.max)).contains(group) else { return nil }
            return [.string(kind), .int(kind == "pinned" ? group : 0)]
        case .premiumBoarding(let rawSource):
            guard case let .record(f) = rawSource,
                  let source = f["source"].flatMap({ LoomAppData.text($0, limit: 64) }), !source.isEmpty else { return nil }
            var out: [String: Value] = ["source": .string(source)]
            if let raw = f["rawSource"], raw != .null { guard let t = LoomAppData.text(raw, limit: 128), !t.isEmpty else { return nil }; out["rawSource"] = .string(t) }
            if let peer = f["peerId"], peer != .null { guard let id = LoomAppData.peerId(peer) else { return nil }; out["peerId"] = .string(id) }
            if let gift = f["gift"], gift != .null {
                guard case let .record(g) = gift, let from = g["from"].flatMap(LoomAppData.peerId),
                      let to = g["to"].flatMap(LoomAppData.peerId), let days = g["days"]?.asInt else { return nil }
                var ng: [String: Value] = ["from": .string(from), "to": .string(to), "days": .int(days)]
                if let slug = g["slug"], slug != .null { guard let t = LoomAppData.text(slug, limit: 512) else { return nil }; ng["slug"] = .string(t) }
                if let unclaimed = g["unclaimed"], unclaimed != .null { guard case let .bool(b) = unclaimed else { return nil }; ng["unclaimed"] = .bool(b) }
                out["gift"] = .record(ng)
            }
            if let giftId = f["giftId"], giftId != .null { guard let t = LoomAppData.text(giftId, limit: 32), Int64(t) != nil else { return nil }; out["giftId"] = .string(t) }
            if let limit = f["giftLimit"], limit != .null { guard let n = limit.asInt else { return nil }; out["giftLimit"] = .int(n) }
            return [.record(out)]
        case .history(_, let rawLimit, let rawCursor):
            guard args.count <= 3 else { return nil }
            let key: Value
            if self == .history {
                guard let peer = args.first.flatMap(LoomAppData.peerId) else { return nil }
                key = .string(peer)
            } else {
                guard let folder = LoomAppData.integer(args.first ?? .int(0)), folder >= 0, folder <= Int(Int32.max) else { return nil }
                key = .int(folder)
            }
            let limit = args.count > 1 ? LoomAppData.integer(rawLimit) : LoomAppData.defaultChatLimit
            guard let limit, limit > 0 else { return nil }
            let cursor = args.count > 2 ? rawCursor : .null
            if cursor != .null {
                guard case let .string(token) = cursor, !token.isEmpty, token.utf8.count <= 128 else { return nil }
            }
            return [key, .int(min(limit, LoomAppData.maxChatLimit)), cursor]
        case .proxyPreview(_, _, _, _, _, let rawEdits):
            guard LoomProxyFields(args.prefix(5)) != nil, let edits = LoomAppData.integer(rawEdits), edits >= 0 else { return nil }
            return args
        case .checkPublicName(let rawUsername, let rawPeerId):
            guard (1...2).contains(args.count) else { return nil }
            let first: Value
            if rawUsername == .null { first = .null }
            else if case .string = rawUsername, let name = LoomAppData.text(rawUsername, limit: 256) { first = .string(name) }
            else { return nil }
            guard args.count == 2 else { return [first] }
            guard let peer = LoomAppData.optionalPeerId(rawPeerId) else { return nil }
            return peer.isEmpty ? [first] : [first, .string(peer)]
        }
    }
}
