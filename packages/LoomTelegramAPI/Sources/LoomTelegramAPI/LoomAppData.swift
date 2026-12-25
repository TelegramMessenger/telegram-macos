import Foundation
import LoomCore

public enum LoomAppDataScope {
    case app
    case account
    case mediaHistory
    case auth
}

public protocol LoomWorkspaceEditing: AnyObject {
    func observeWorkspace(_ update: @escaping (Value) -> Void) -> () -> Void
    func execute(_ command: LoomWorkspaceCommand)
}

public protocol LoomAppDataHost: AnyObject {
    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void
    func perform(_ request: LoomActionRequest, call: LoomCall)
    func write(_ request: LoomWriteRequest, call: LoomCall)
}

public extension LoomAppDataHost {
    func observe(_: LoomReadRequest, call _: LoomCall, update _: @escaping (Value) -> Void) -> () -> Void { {} }
    func perform(_: LoomActionRequest, call _: LoomCall) {}
    func write(_: LoomWriteRequest, call: LoomCall) { call.fail(.string("unsupported")) }
}

public typealias LoomTranslationCatalog = () -> (language: String, codes: [(code: String, name: String)], supported: Set<String>)

public struct LoomSponsoredActions {
    public let viewed: (Data) -> Void
    public let opened: (Data, Bool) -> Void
    public let removed: (Data) -> Void

    public init(viewed: @escaping (Data) -> Void, opened: @escaping (Data, Bool) -> Void, removed: @escaping (Data) -> Void) {
        (self.viewed, self.opened, self.removed) = (viewed, opened, removed)
    }
}

public protocol LoomDraftSession: AnyObject {
    func prepareDraft() -> (Int, String)
    func commitSend(snapshotId: Int, mode: String)
}

public protocol LoomMediaPlayback: LoomPlaybackSlot {
    var allowsConsumption: Bool { get }
    func play(resource: @escaping (@escaping (URL?) -> Void) -> () -> Void)
    func stop()
    func releasePlayback()
    func dissolve(_ origin: AnyObject?, element: String, excluding: String)
}

public protocol LoomPlaybackSlot: AnyObject {
    func observePlayback(_ update: @escaping (Value) -> Void) -> () -> Void
    func replay()
}


public struct LoomLocationVenue: Equatable, Sendable {
    public let latitude: Double, longitude: Double
    public let venueId: String?, title: String?, address: String?, provider: String?, type: String?
    public let country: String?, state: String?, city: String?, street: String?
    public let queryId: Int64?, resultId: String?
    public init(latitude: Double, longitude: Double, venueId: String? = nil, title: String? = nil, address: String? = nil, provider: String? = nil, type: String? = nil, country: String? = nil, state: String? = nil, city: String? = nil, street: String? = nil, queryId: Int64? = nil, resultId: String? = nil) {
        (self.latitude, self.longitude, self.venueId, self.title, self.address, self.provider, self.type) = (latitude, longitude, venueId, title, address, provider, type)
        (self.country, self.state, self.city, self.street, self.queryId, self.resultId) = (country, state, city, street, queryId, resultId)
    }
}

public protocol LoomShareHost: AnyObject {
    var shareHasFolders: Bool { get }
    var shareHasLink: Bool { get }
    var shareIsSelectCallback: Bool { get }
    var shareIsDelivery: Bool { get }
    var shareDefaultSelectedIds: [Int64] { get }
    var shareExcludedPeerIds: Set<Int64> { get }
    var shareTopItems: (topSeparator: String, bottomSeparator: String, selectable: Bool, items: [(peer: Any, status: String?)])? { get }
    var shareAIFolderId: Int32 { get }
    var shareAIFolderTitle: String { get }
    func shareObserveAITargets(_ update: @escaping ([(id: Int32, title: String, status: String, peer: Any, date: Int32, badge: Bool)]) -> Void) -> () -> Void
    func shareFilterId(_ filter: Any) -> Int32
    func shareCanDisplayPeer(_ peer: Any) -> Bool
    func shareCanPerformToCommunityChild(_ peer: Any) -> Bool
    func shareFormatPresence(_ view: Any) -> Any?
    func sharePeerDisplay(_ peer: Any, rendered: Any?, presence: Any?, autoDeletion: Int32?) -> (title: String, tokenTitle: String, status: String, statusActive: Bool, isForum: Bool, countsTowardLimit: Bool)
    func shareFilterStrangers(_ remote: [Any], query: String) -> [Any]
    func shareIsSavedMessagesQuery(_ query: String) -> Bool
    func shareUpdateAvatars(_ peers: [Any])
    func shareRegisterTopicIcon(key: String, fileId: Int64?, title: String, iconColor: Int32, isGeneral: Bool)
    func shareSearchUsed()
    func shareCopyLink()
    func shareLimitReached()
    func shareNavigated(_ kind: String)
    func shareResetPending()
    func sharePremiumRequired(peerId: Int64, text: String, button: String)
    func shareSendToAI(targetId: Int32, comment: String) -> Bool
    func sharePickScheduleDate(_ done: @escaping (Int) -> Void)
    func shareShowEmoji(elementId: String, call: LoomCall, picked: @escaping (String, String?) -> Void)
    func shareTooltip(elementId: String, text: String, target: String?, call: LoomCall)
    func shareUpdateMentions(text: String, entities: Value, peerIds: [Int64], anchorId: String, call: LoomCall, picked: @escaping (String, Value) -> Void)
    func shareSelectRecipient(peerId: Int64, threadId: Int64?, comment: String, entities: Value, activation: String, paidStars: [Int64: Int64], balance: Int64?, reply: @escaping (String) -> Void)
    func shareSubmit(peerIds: [Int64], threadIds: [Int64: Int64], comment: String, entities: Value, mode: String, scheduleTimestamp: Int, activation: String, paidStars: [Int64: Int64], blocked: (failedIds: [String], target: String, targetId: String, waitSeconds: Int32?, blocker: String)?, restrictionPeerIds: [Int64], balance: Int64?, reply: @escaping (Value) -> Void)
}

public protocol LoomLocationPickerHost: AnyObject {
    var locationPeerId: Int64 { get }
    var locationIsStory: Bool { get }
    func locationFocus(latitude: Double?, longitude: Double?, span: Double, animated: Bool)
    func locationZoom(factor: Double)
    func locationConfirmSend(_ invoke: @escaping () -> Void)
    func locationMergeVenues(_ venues: [String: LoomLocationVenue])
    func locationSetChoices(exact: LoomLocationVenue?, city: LoomLocationVenue?)
    func locationSetStoryResult(_ result: LoomLocationVenue, country: String?)
}

public protocol LoomTranslateHost: AnyObject {
    var translateInputMode: Bool { get }
    var translateIsRichMessage: Bool { get }
    var translateConfigMode: String { get }
    var translateText: String { get }
    var translateEntities: [Any] { get }
    var translateBlocks: [(String, [Any])] { get }
    var translateMessageId: (peerId: Int64, namespace: Int32, id: Int32)? { get }
    var translateAlwaysUsePeerId: Int64? { get }
    var translateRichPage: Any? { get }
    func translatePrepare(width: Double, collapsed: Double, minimum: Double) -> Double?
    func translateSetPage(_ page: Any?)
    func translateDisplayEntities(_ entities: [Any]) -> Value
    func translatePlainPreview(_ page: Any) -> (String, [Any])
    func translateObserveSettings(_ update: @escaping (String, String?, Bool, Any?, Value) -> Void) -> () -> Void
    func translateClearSettings()
    func translateCloudStyle(mode: String, language: String, emojify: Bool, ref: Any?) -> Any?
    func translateAlternative(text: String, from: String?, to: String, done: @escaping (String?, String?) -> Void) -> () -> Void
    func translateCopy(text: String, entities: [Any])
    func translateApply(send: Bool, text: String, entities: [Any], page: Any?)
    func translateTone(_ tone: String)
    func translateEntireChat()
    func translateOpenCocoon()
    func translateEditStyle(_ style: Any?, done: @escaping (Int64?, Bool) -> Void)
}

public enum LoomPasskeyAuthorization {
    case authorized(id: String, clientData: String, attestation: Data)
    case cancelled, failed
}

public struct LoomProxyFields {
    public let kind: String
    public let host: String
    public let port: String
    public let username: String?
    public let hasPassword: Bool

    public init(_ kind: String, _ host: String, _ port: String, _ username: String?, _ hasPassword: Bool) {
        (self.kind, self.host, self.port, self.username, self.hasPassword) = (kind, host, port, username, hasPassword)
    }

    public init?(_ args: ArraySlice<Value>) {
        guard args.count == 5, let kind = args.first?.asString, ["socks5", "mtp", "web"].contains(kind),
              let host = args.dropFirst().first?.asString, host.utf8.count <= 16384,
              let port = args.dropFirst(2).first?.asString, port.utf8.count <= 16384,
              let user = args.dropFirst(3).first, user == .null || (user.asString?.utf8.count ?? 16385) <= 16384,
              case let .bool(hasPassword)? = args.last else { return nil }
        self.kind = kind
        self.host = host
        self.port = port
        username = user.asString
        self.hasPassword = hasPassword
    }
}

public indirect enum LoomProfileCommand {
    case colors, birthdayPrivacy, pickBirthday, limit(about: Bool, length: Int)
    case pickAvatar(String, String), cancelAvatar, active(Bool), dispose
}

public enum LoomThemeCommand {
    case pick(String, confirmed: Bool), accent(String), edit(String), remove(String)
    case dark(confirmed: Bool), dockIcon(String), reset
}

public struct LoomAppSetting {
    public enum Kind: Equatable {
        case bool
        case int(ClosedRange<Int>, step: Int)
        case double(ClosedRange<Double>)
        case choice([String])
        case subset([String])
    }

    public let key: String
    public let kind: Kind
    public let observe: (@escaping (Value) -> Void) -> () -> Void
    public let write: (Value) -> Void

    public init(_ key: String, _ kind: Kind, observe: @escaping (@escaping (Value) -> Void) -> () -> Void, write: @escaping (Value) -> Void) {
        self.key = key
        self.kind = kind
        self.observe = observe
        self.write = write
    }

    public func normalized(_ value: Value) -> Value? {
        switch kind {
        case .bool:
            if case let .bool(on) = value { return .bool(on) }
            return nil
        case let .int(range, step):
            switch value {
            case .int, .double:
                guard let number = LoomAppData.integer(value), range.contains(number), step > 0, (number - range.lowerBound) % step == 0 else { return nil }
                return .int(number)
            default: return nil
            }
        case let .double(range):
            switch value {
            case let .int(number) where range.contains(Double(number)): return .double(Double(number))
            case let .double(number) where number.isFinite && range.contains(number): return .double(number)
            default: return nil
            }
        case let .choice(options):
            guard case let .string(text) = value, options.contains(text) else { return nil }
            return .string(text)
        case let .subset(options):
            guard case let .list(items) = value else { return nil }
            var chosen = Set<String>()
            for item in items {
                guard case let .string(text) = item, options.contains(text) else { return nil }
                chosen.insert(text)
            }
            return .list(options.filter(chosen.contains).map(Value.string))
        }
    }
}

public struct LoomAppDataUpdate {
    public let value: Value
    public let native: Any?

    public init(_ value: Value, native: Any? = nil) {
        self.value = value
        self.native = native
    }
}

public protocol LoomAppDataBackend: AnyObject {
    var hub: LoomAppDataHub { get }
    func observePremium(_ update: @escaping (Bool) -> Void) -> () -> Void
    func workspace(_ call: LoomCall) -> (any LoomWorkspaceEditing)?
    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void
    func startScoped(_ request: LoomReadRequest, for call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void
    func startScoped(_ request: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void
    func present(_ native: Any, for call: LoomCall)
    func setting(_ key: String) -> LoomAppSetting?
    func perform(_ request: LoomActionRequest, _ call: LoomCall)
    func write(_ request: LoomWriteRequest, _ call: LoomCall)
}

public extension LoomAppDataBackend {
    func observePremium(_ update: @escaping (Bool) -> Void) -> () -> Void { {} }
    func startScoped(_ request: LoomReadRequest, for call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        start(request, emit)
    }

    func workspace(_: LoomCall) -> (any LoomWorkspaceEditing)? { nil }

    func startScoped(_ request: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        start(request) { emit($0.value) }
    }

    func write(_: LoomWriteRequest, _ call: LoomCall) {
        call.fail(.string("unsupported"))
    }
}

public final class LoomAppDataHub {
    private final class Upstream {
        var subscribers: [(id: Int, update: (LoomAppDataUpdate) -> Void)] = []
        var latest: LoomAppDataUpdate?
        var cancel: (() -> Void)?
        var stopped = false
    }

    private var upstreams: [[Value]: Upstream] = [:]
    private var nextId = 0
    public private(set) var starts = 0
    public private(set) var stops = 0

    public init() {}

    var activeKeys: Int { upstreams.count }

    public func subscribe(_ key: [Value], start: (@escaping (LoomAppDataUpdate) -> Void) -> () -> Void, _ update: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        if let upstream = upstreams[key] {
            upstream.subscribers.append((id, update))
            if let latest = upstream.latest { update(latest) }
        } else {
            let upstream = Upstream()
            upstream.subscribers.append((id, update))
            upstreams[key] = upstream
            starts += 1
            let cancel = start { [weak upstream] value in
                guard let upstream else { return }
                if Thread.isMainThread {
                    LoomAppDataHub.deliver(value, to: upstream)
                } else {
                    DispatchQueue.main.async { LoomAppDataHub.deliver(value, to: upstream) }
                }
            }
            if upstream.stopped || upstreams[key] !== upstream {
                cancel()
            } else {
                upstream.cancel = cancel
            }
        }
        return { [weak self] in self?.unsubscribe(key, id) }
    }

    private static func deliver(_ value: LoomAppDataUpdate, to upstream: Upstream) {
        guard !upstream.stopped, upstream.latest?.value != value.value else { return }
        upstream.latest = value
        for subscriber in upstream.subscribers {
            subscriber.update(value)
        }
    }

    private func unsubscribe(_ key: [Value], _ id: Int) {
        guard let upstream = upstreams[key] else { return }
        upstream.subscribers.removeAll { $0.id == id }
        guard upstream.subscribers.isEmpty else { return }
        upstreams[key] = nil
        upstream.stopped = true
        stops += 1
        let cancel = upstream.cancel
        upstream.cancel = nil
        cancel?()
    }
}

public enum LoomAppData {
    public static func installTokenizer(_ libraries: LoomLibraries, _ tokenize: @escaping (String) -> [Value]) {
        libraries.implement("app.wordTokens") { .list(tokenize($0.first?.text ?? "")) }
    }

    public static func installDrawer(_ libraries: LoomLibraries, observe: @escaping (@escaping (Value) -> Void) -> () -> Void, perform: @escaping (String, String) -> Void) {
        libraries.implementSource("skin.account") { _, _, update in observe(update) }
        for action in ["open", "switchAccount", "night", "status", "show"] {
            libraries.implementAction("skin." + action) { args, _ in perform(action, args.first?.text ?? "") }
        }
    }

    public static let defaultChatLimit = 50
    public static let maxChatLimit = 200
    public static let maxPeerList = 5000

    static func peerIds(_ value: Value, limit: Int) -> [String]? {
        guard let list = value.asList, list.count <= limit else { return nil }
        var seen = Set<String>()
        var ids: [String] = []
        for item in list {
            guard let id = peerId(item) else { return nil }
            if seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }

    public static let businessCategoryNames = ["existingChats", "newChats", "contacts", "nonContacts"]

    public static func businessCategories(_ value: Value) -> [String]? {
        guard let list = value.asList, list.count <= businessCategoryNames.count else { return nil }
        let names = list.compactMap(\.asString)
        guard names.count == list.count, names.allSatisfy(businessCategoryNames.contains) else { return nil }
        return businessCategoryNames.filter(names.contains)
    }

    public static func businessRecipients(_ value: Value) -> Value? {
        guard let list = value.asList, list.count <= 500 else { return nil }
        var ids: [Value] = []
        for item in list {
            if let name = item.asString, businessCategoryNames.contains(name) {
                ids.append(.string(name))
            } else if let id = peerId(item) {
                ids.append(.string(id))
            } else {
                return nil
            }
        }
        return .list(ids)
    }

    static func businessMessageKind(_ value: Value) -> String? {
        guard let kind = value.asString, kind == "away" || kind == "greetings" else { return nil }
        return kind
    }

    static func peerId(_ value: Value) -> String? {
        switch value {
        case let .int(number): return String(number)
        case let .string(text):
            guard let number = Int64(text) else { return nil }
            return String(number)
        case let .double(number) where number.isFinite && number.rounded() == number && abs(number) < 9.2e18: return String(Int64(number))
        default: return nil
        }
    }

    public static func optionalPeerId(_ value: Value) -> String? {
        if value == .null || value == .string("") { return "" }
        return peerId(value)
    }

    public static func inviteSpec(_ value: Value, create: Bool) -> Value? {
        guard case let .record(spec) = value, Set(spec.keys).isSubset(of: ["title", "expireDate", "usageLimit", "requestNeeded", "stars"]) else { return nil }
        func count(_ key: String, minimum: Int) -> Value? {
            switch spec[key] ?? .null {
            case .null: return .null
            case let .int(n) where n >= minimum && n <= Int(Int32.max): return .int(n)
            case let .double(n) where n.rounded() == n && n >= Double(minimum) && n <= Double(Int32.max): return .int(Int(n))
            default: return nil
            }
        }
        guard let title = LoomAppData.text(spec["title"] ?? .null, limit: 256),
              let expireDate = count("expireDate", minimum: 0), let usageLimit = count("usageLimit", minimum: 0),
              let stars = count("stars", minimum: 1), create || stars == .null else { return nil }
        let requestNeeded = spec["requestNeeded"] ?? .null
        switch requestNeeded {
        case .null, .bool: break
        default: return nil
        }
        return .record(["title": spec["title"] == nil || spec["title"] == .null ? .null : .string(title), "expireDate": expireDate,
                        "usageLimit": usageLimit, "requestNeeded": requestNeeded, "stars": stars])
    }

    static func inviteLink(_ value: Value) -> String? {
        guard case let .string(link) = value, !link.isEmpty, link.utf8.count <= 512 else { return nil }
        return link
    }

    public static func pollOptions(_ value: Value) -> [Data]? {
        guard let values = value.asList else { return nil }
        let options = values.compactMap { $0.asString.flatMap { Data(base64Encoded: $0) } }
        return options.count == values.count ? options : nil
    }

    static func text(_ value: Value, limit: Int) -> String? {
        switch value {
        case .null: return ""
        case let .string(text) where text.utf8.count <= limit: return text
        default: return nil
        }
    }

    static func botUsername(_ value: Value) -> String? {
        guard let name = username(value), (5...32).contains(name.utf8.count),
              let first = name.utf8.first, !(48...57).contains(first),
              name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }) else { return nil }
        return name
    }

    public static func username(_ value: Value) -> String? {
        guard case let .string(text) = value, !text.isEmpty, text.utf8.count <= 64 else { return nil }
        return text
    }

    static func giftMessage(_ args: ArraySlice<Value>) -> [Value]? {
        guard args.count == 2, let first = args.first, let text = text(first, limit: 16384),
              let last = args.last, let entities = entities(last) else { return nil }
        return [.string(text), entities]
    }

    static func entities(_ value: Value) -> Value? {
        switch value {
        case .null: return .list([])
        case let .list(items) where items.count <= 200:
            for item in items {
                guard case let .record(fields) = item, let offset = fields["offset"].flatMap(integer), let length = fields["length"].flatMap(integer),
                      offset >= 0, length > 0, fields["type"]?.asString != nil else { return nil }
            }
            return .list(items)
        default: return nil
        }
    }

    static func reaction(_ value: Value) -> Value? {
        guard case let .record(fields) = value else { return nil }
        if case let .string(emoji)? = fields["builtin"], !emoji.isEmpty, emoji.utf8.count <= 64 { return .record(["builtin": .string(emoji)]) }
        if let custom = fields["custom"].flatMap(integer), custom != 0 { return .record(["custom": .int(custom)]) }
        if case let .string(raw)? = fields["custom"], let custom = Int64(raw), custom != 0 { return .record(["custom": .string(String(custom))]) }
        if fields["stars"] == .bool(true) { return .record(["stars": .bool(true)]) }
        return nil
    }

    static let stickerKinds = ["stickers", "emoji", "masks"]

    static func stickerKind(_ value: Value) -> String? {
        guard case let .string(kind) = value, stickerKinds.contains(kind) else { return nil }
        return kind
    }

    static func downloadKind(_ value: Value) -> String? {
        guard case let .string(kind) = value, ["photo", "video", "file"].contains(kind) else { return nil }
        return kind
    }

    static let notificationCategories: Set<String> = ["privateChats", "groupChats", "channels", "stories"]
    static let notificationToggles: Set<String> = ["allAccounts", "enabled", "previews", "attention", "inFocus", "inAppSounds", "badge", "groups", "channels", "countMessages", "contactsJoined", "secretChats", "calls"]

    static func notificationCategory(_ value: Value) -> String? {
        guard case let .string(category) = value, notificationCategories.contains(category) else { return nil }
        return category
    }

    static func toneTarget(_ value: Value?) -> Value? {
        guard let value, value != .null else { return .record(["kind": .string("app")]) }
        guard case let .record(fields) = value, case let .string(kind)? = fields["kind"] else { return nil }
        switch kind {
        case "app", "reactions": return .record(["kind": .string(kind)])
        case "category", "peer":
            guard case let .string(category)? = fields["category"], notificationCategories.contains(category) else { return nil }
            guard kind == "peer" else { return .record(["kind": .string(kind), "category": .string(category)]) }
            guard let peer = fields["peer"].flatMap(peerId) else { return nil }
            return .record(["kind": .string(kind), "category": .string(category), "peer": .string(peer)])
        default: return nil
        }
    }

    static func toneId(_ value: Value) -> Bool {
        guard case let .string(id) = value, !id.isEmpty, id.utf8.count <= 64 else { return false }
        return true
    }

    static func shortcutEntries(_ value: Value, id: String) -> Value? {
        guard case let .list(items) = value, items.count <= 1024 else { return nil }
        return .list(items.compactMap { item in
            guard case let .record(record) = item, case let .string(name)? = record[id], case let .string(key)? = record["key"],
                  !name.isEmpty, name.utf8.count <= 256, key.utf8.count <= 128 else { return nil }
            return .record([id: .string(name), "key": .string(key)])
        })
    }

    static func languageCode(_ value: Value) -> String? {
        guard case let .string(code) = value, !code.isEmpty, code.utf8.count <= 64,
              code.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else { return nil }
        return code
    }

    static func coordinate(_ value: Value) -> Value? {
        guard case let .record(r) = value, let lat = r["latitude"]?.asDouble, let lon = r["longitude"]?.asDouble, lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return .record(["latitude": .double(lat), "longitude": .double(lon)])
    }
    static func optionalCoordinate(_ value: Value) -> Value? { value == .null ? .null : coordinate(value) }

    public static func collectionId(_ value: Value) -> String? {
        guard let id = peerId(value), id != "0" else { return nil }
        return id
    }

    public static let adminRightNames: Set<String> = [
        "changeInfo", "postMessages", "editMessages", "deleteMessages", "banUsers", "inviteUsers", "pinMessages", "addAdmins",
        "manageCalls", "anonymous", "postStories", "editStories", "deleteStories", "manageTopics", "welcome", "manageDirect",
        "manageRanks", "manageLinkedPeers", "manageWelcomeMessages",
    ]
    public static func messageId(_ value: Value) -> Int? {
        guard let id = integer(value), id > 0, id <= Int(Int32.max) else { return nil }
        return id
    }

    public static func businessHours(_ value: Value) -> Value? {
        guard case let .record(fields) = value, case let .string(timezone)? = fields["timezone"], !timezone.isEmpty, timezone.utf8.count <= 128,
              case let .list(items)? = fields["intervals"], items.count <= 7 * 24 else { return nil }
        var intervals: [Value] = []
        for item in items {
            guard case let .list(pair) = item, pair.count == 2, let start = integer(pair[0]), let end = integer(pair[1]),
                  start >= 0, start < end, end <= 2 * 7 * 24 * 60 else { return nil }
            intervals.append(.list([.int(start), .int(end)]))
        }
        return .record(["timezone": .string(timezone), "intervals": .list(intervals)])
    }

    public static func proxyServer(_ value: Value) -> Value? {
        guard case let .record(fields) = value, case let .string(kind)? = fields["kind"], ["socks5", "mtp", "web"].contains(kind),
              case let .string(host)? = fields["host"], !host.isEmpty, host.utf8.count <= 255,
              let port = fields["port"].flatMap(integer), (0...65535).contains(port) else { return nil }
        var server: [String: Value] = ["kind": .string(kind), "host": .string(host), "port": .int(port)]
        for key in ["username", "password", "secret", "path"] {
            switch fields[key] {
            case nil, .null?:
                continue
            case let .string(text)? where text.utf8.count <= 1024:
                server[key] = .string(text)
            default: return nil
            }
        }
        return .record(server)
    }

    public static func integer(_ value: Value) -> Int? {
        switch value {
        case let .int(number): return number
        case let .double(number) where number.isFinite && number.rounded() == number && abs(number) < 9.2e18: return Int(number)
        case let .string(text): return Int(text)
        default: return nil
        }
    }

    private static func hasURLScheme(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
    }

    public static func caseNormalizedURL(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasScheme = hasURLScheme(trimmed)
        guard var components = URLComponents(string: hasScheme ? trimmed : "https://" + trimmed) else {
            return trimmed.lowercased()
        }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        guard let normalized = components.url?.absoluteString else {
            return trimmed.lowercased()
        }
        return hasScheme ? normalized : String(normalized.dropFirst("https://".count))
    }

    public static func install(_ libraries: LoomLibraries, transferAddress: @escaping (String) -> String? = { _ in nil }, qrMatrix: @escaping (String) -> Value = { _ in .null }, formatPhone: @escaping (String) -> String = { $0 }, linkRuns: @escaping (String) -> [Value] = { [["text": .string($0)]] }, fullDate: @escaping (Int32) -> String = { _ in "" }, listDate: @escaping (Int32) -> String = { _ in "" }, formatDay: @escaping (Date) -> String = { _ in "" }, shortTime: @escaping (Date) -> String = { _ in "" }, formatDistance: @escaping (Double) -> String = { _ in "" }, compareNames: @escaping (String, String) -> ComparisonResult = { $0.localizedStandardCompare($1) }, linkAddress: @escaping (String) -> String = { _ in "" }, detectExternalURL: @escaping (String) -> String? = { _ in nil }, translationCatalog: @escaping LoomTranslationCatalog = { ("en", [], []) }, appendShortcut: @escaping (String, String) -> Value = { _, _ in .null }, sidebarSymbol: @escaping (String, Double, Double, String) -> Value = { _, _, _, _ in .null }, newsPure: @escaping (String, [Value]) -> Value = { _, _ in .null }, backend: @escaping (LoomCall, LoomAppDataScope) -> (any LoomAppDataBackend)?) {
        libraries.implement("ai.appendShortcutStep") { args in
            guard args.count == 2, let script = args.first?.asString, let step = args.last?.asString else { return .null }
            return appendShortcut(script, step)
        }
        libraries.implement("assistantSidebar.symbol") { args in
            var decoder = AppDataDecoder(args)
            guard args.count == 4, let name = decoder.value().asString, let size = decoder.value().asFiniteDouble,
                  let width = decoder.value().asFiniteDouble, let color = decoder.value().asString else { return .null }
            return sidebarSymbol(name, size, width, color)
        }
        libraries.implement("newsList.menu") { newsPure("newsList.menu", $0) }
        libraries.implement("newsHome.unreadCounts") { newsPure("newsHome.unreadCounts", $0) }
        libraries.implement("newsSettings.languages") { _ in
            let catalog = translationCatalog(), locale = Locale(identifier: catalog.language)
            let items = catalog.codes.map { ($0.code, locale.localizedString(forLanguageCode: $0.code).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? $0.name) }
            return .list(items.sorted { ($0.0 == catalog.language) != ($1.0 == catalog.language) ? $0.0 == catalog.language : $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }.map { ["code": .string($0.0), "title": .string($0.1)] })
        }
        libraries.implement("newsSettings.defaultLanguage") { _ in let c = translationCatalog(); return .string(c.supported.contains(c.language) ? c.language : "en") }
        libraries.implement("app.urlDecode") { args in
            args.first?.asString?.removingPercentEncoding.map(Value.string) ?? .null
        }
        libraries.implement("app.urlDetect") { args in
            args.first?.asString.flatMap(detectExternalURL).map(Value.string) ?? .null
        }
        libraries.implement("app.urlNormalize") { args in
            .string(caseNormalizedURL(args.first?.asString ?? ""))
        }
        libraries.implement("app.urlAuthority") { args in
            let url = args.first?.asString ?? ""
            let hasScheme = hasURLScheme(url)
            let components = URLComponents(string: hasScheme ? url : "https://" + url)
            return .record([
                "hasScheme": .bool(hasScheme),
                "host": components?.host.map(Value.string) ?? .null,
                "user": components?.user.map(Value.string) ?? .null,
            ])
        }
        libraries.implement("app.isLetter") { .bool($0.first?.text.first?.isLetter == true) }
        libraries.implement("app.localizedOrder") { args in
            let titles = (args.first?.asList ?? []).map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            let letters = titles.map { $0.rangeOfCharacter(from: .letters) != nil }
            let first = args.count > 1 && args.dropFirst().first?.isTruthy == true
            return .list(titles.indices.sorted { a, b in
                if first && letters[a] != letters[b] { return letters[a] }
                return compareNames(titles[a], titles[b]) == .orderedAscending
            }.map(Value.int))
        }
        libraries.implement("app.linkRuns") { args in
            .list(linkRuns(args.first?.text ?? ""))
        }
        libraries.implement("payments.transferAddress") { args in
            guard let text = args.first?.asString, text.utf8.count <= 8192 else { return .null }
            return transferAddress(text).map(Value.string) ?? .null
        }
        libraries.implement("payments.transferLink") { args in
            guard let text = args.first?.asString, text.utf8.count <= 8192 else { return .null }
            let link = LoomTransferLink(text)
            return ["address": .string(link.address), "amount": link.amount.map { .int(Int($0)) } ?? .null, "comment": link.comment.map(Value.string) ?? .null]
        }
        var lastQR: (String, Value)?
        libraries.implement("app.qrMatrix") { args in
            guard args.count == 1, let text = args.first?.asString, !text.isEmpty, text.utf8.count <= 4096 else { return .null }
            if let (previous, matrix) = lastQR, previous == text { return matrix }
            let matrix = qrMatrix(text)
            lastQR = (text, matrix)
            return matrix
        }
        libraries.implement("app.now") { _ in .double(Date().timeIntervalSince1970) }
        libraries.implement("app.formatPhone") { args in
            guard let number = args.first?.asString, !number.isEmpty, number.utf8.count <= 64 else { return .string(args.first?.asString ?? "") }
            return .string(formatPhone(number))
        }
        libraries.implement("app.fullDate") { args in
            guard let seconds = args.first.flatMap(integer), seconds > 0, let timestamp = Int32(exactly: seconds) else { return .string("") }
            return .string(fullDate(timestamp))
        }
        libraries.implement("app.listDate") { args in
            guard let seconds = args.first.flatMap(integer), seconds > 0, let timestamp = Int32(exactly: seconds) else { return .string("") }
            return .string(listDate(timestamp))
        }
        libraries.implement("app.dateMoment") { args in
            guard let seconds = args.first?.asDouble, seconds.isFinite else { return .null }
            let date = Date(timeIntervalSince1970: seconds), calendar = Calendar.current
            let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
            let withTime = args.count < 2 || args.dropFirst().first?.isTruthy == true
            return [
                "start": .int(Int(calendar.startOfDay(for: date).timeIntervalSince1970)), "title": .string(formatDay(date)),
                "today": .bool(calendar.isDateInToday(date)), "hours": .int(parts.hour ?? 0), "minutes": .int(parts.minute ?? 0),
                "seconds": .int(parts.second ?? 0), "time": withTime ? .string(shortTime(date)) : .null,
            ]
        }
        libraries.implement("app.formatDistance") { args in
            guard let meters = args.first?.asDouble, meters.isFinite, meters >= 0, meters <= 1_000_000_000 else { return .string("") }
            return .string(formatDistance(meters))
        }
        libraries.implement("messages.linkAddress") { args in
            guard args.count == 1, let text = args.first?.asString, text.utf8.count <= 65536 else { return .string("") }
            return .string(linkAddress(text))
        }
        for name in LoomWorkspaceCommand.actions {
            libraries.implementAction(name) { args, call in
                guard let command = LoomWorkspaceCommand.decode(name, args) else { return }
                backend(call, .account)?.workspace(call)?.execute(command)
            }
        }
        libraries.implementSource("account.isPremium") { args, call, update in
            guard args.isEmpty, let account = backend(call, .account) else { return {} }
            return account.hub.subscribe(["account.isPremium"], start: { emit in
                account.observePremium { emit(LoomAppDataUpdate(.bool($0))) }
            }, { update($0.value) })
        }
        let credentials = LoomStreamCredentials()
        libraries.implement("rtmp.credential", credentials.value)
        for read in LoomAppDataRead.allCases {
            libraries.implementSource(read.rawValue) { args, call, update in
                guard let backend = backend(call, read.scope), let request = LoomReadRequest(read, args) else {
                    update(.null)
                    return {}
                }
                if read.route == .scoped { return backend.startScoped(request, call, update) }
                if read.route == .credentials {
                    return credentials.subscribe(backend, request: request, update: update)
                }
                let deliver: (LoomAppDataUpdate) -> Void = { [weak backend] payload in
                    if let native = payload.native { backend?.present(native, for: call) }
                    update(payload.value)
                }
                if read.route == .native {
                    return backend.startScoped(request, for: call, deliver)
                }
                if read.route == .setting {
                    guard case let .setting(key) = request.fields, let setting = backend.setting(key) else {
                        update(.null)
                        return {}
                    }
                    return backend.hub.subscribe([.string(read.rawValue)] + request.values, start: { emit in
                        setting.observe { emit(LoomAppDataUpdate($0)) }
                    }, deliver)
                }
                return backend.hub.subscribe([.string(read.rawValue)] + request.values, start: { [weak backend] emit in
                    backend?.start(request, emit) ?? {}
                }, deliver)
            }
        }
        for action in LoomAppDataAction.allCases {
            libraries.implementAction(action.rawValue) { args, call in
                guard let backend = backend(call, action.scope), let request = LoomActionRequest(action, args) else { return }
                backend.perform(request, call)
            }
        }
        for write in LoomAppDataWrite.allCases {
            libraries.implementAsync(write.rawValue) { args, call in
                guard let backend = backend(call, write.scope) else { return call.fail(.string("no account")) }
                guard let request = LoomWriteRequest(write, args) else { return call.fail(.string("invalid")) }
                backend.write(request, call)
            }
            if libraries.function(write.rawValue, kind: .action) != nil {
                libraries.implementAction(write.rawValue) { args, call in
                    guard let backend = backend(call, write.scope), let request = LoomWriteRequest(write, args) else { return }
                    backend.write(request, call)
                }
            }
        }
        libraries.implementAction("settings.set") { args, call in
            _ = write(args, backend: backend(call, .app))
        }
        libraries.implementAsync("settings.set") { args, call in
            if let failure = write(args, backend: backend(call, .app)) {
                call.fail(.string(failure))
            } else {
                call.reply(.bool(true))
            }
        }
    }

    static func write(_ args: [Value], backend: (any LoomAppDataBackend)?) -> String? {
        guard let backend else { return "no account" }
        guard args.count == 2, let key = args.first?.asString, let input = args.last else { return "settings.set needs a key and a value" }
        guard let setting = backend.setting(key) else { return "\(key) is not a setting documents may change" }
        guard let value = setting.normalized(input) else { return "\(input.text) is not a valid value for \(key)" }
        setting.write(value)
        return nil
    }
}

public final class LoomAppDataRequests {
    private var requests: [String: (LoomAppDataAction, () -> Void)] = [:]

    public init() {}

    public func reserve(_ action: LoomAppDataAction, _ start: @escaping () -> Void) -> String {
        let key = UUID().uuidString
        requests[key] = (action, start)
        return key
    }

    public func start(_ action: LoomAppDataAction, _ key: String) {
        guard requests[key]?.0 == action else { return }
        requests.removeValue(forKey: key)?.1()
    }

    public func cancel(_ key: String) { requests[key] = nil }
}
