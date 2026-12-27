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
        case .audienceNames(let rawAudiences):
            guard case let .record(groups) = rawAudiences, groups.keys.allSatisfy({ ["everyone", "contacts", "friends", "selected"].contains($0) }),
                  groups.values.allSatisfy({ LoomAppData.peerIds($0, limit: 100_000) != nil }) else { return nil }
            return args
        case .limitUsage(_, let rawGroup):
            guard let kind = args.first?.asString, ["none", "pinned", "folders", "savedGifs", "favedStickers", "publicLinks"].contains(kind) else { return nil }
            let group = args.count > 1 ? LoomAppData.integer(rawGroup) ?? 0 : 0
            guard (0...Int(Int32.max)).contains(group) else { return nil }
            return [.string(kind), .int(kind == "pinned" ? group : 0)]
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
