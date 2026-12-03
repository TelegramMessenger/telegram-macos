import Foundation
import LoomAssetWire
import LoomTelegramAPI

public enum LoomPluginError: LocalizedError, Equatable {
    case invalid(String)
    case denied(String)
    case unavailable(String)
    case budget(String)

    public var errorDescription: String? {
        switch self {
        case let .invalid(reason), let .denied(reason), let .unavailable(reason), let .budget(reason):
            return reason
        }
    }
}

public struct LoomPluginVersion: Codable, Comparable, Hashable, CustomStringConvertible {
    private let parts: [UInt32]
    public var description: String { parts.map(String.init).joined(separator: ".") }

    public init(_ value: String) throws {
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = components.compactMap { UInt32($0) }
        guard components.count == 3, numbers.count == 3,
              numbers.map(String.init).joined(separator: ".") == value else {
            throw LoomPluginError.invalid("Expected a version in major.minor.patch form")
        }
        parts = numbers
    }

    public init(from decoder: Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }

    public static let initial = try! Self("1.0.0")
}

public enum LoomPluginWidgetSize: String, Codable, CaseIterable {
    case compact
    case medium
}

public enum LoomPluginPoint: String, Codable, CaseIterable {
    case messageMenu, message, chatMenu, chatHeader, chatInputAccessory, sidePanel, floatingPanel, settings, chatListBadge, link, command, widget
    case page, modal, tab, overlay
    case newMessage, messageEdit, messageDelete, reaction, readState, typing, chatListChange, call, storyPosted, timer

    public var background: Bool {
        switch self {
        case .newMessage, .messageEdit, .messageDelete, .reaction, .readState,
             .typing, .chatListChange, .call, .storyPosted, .timer:
            return true
        default:
            return false
        }
    }

    public var eventKind: TelegramEventKind? {
        switch self {
        case .newMessage: return .newMessage
        case .messageEdit: return .edit
        case .messageDelete: return .delete
        case .reaction: return .reaction
        case .readState: return .readState
        case .typing: return .typing
        case .chatListChange: return .chatListChange
        case .call: return .call
        case .storyPosted: return .storyPosted
        default: return nil
        }
    }

    public var requiredEventPermission: String? {
        eventKind?.permission.rawValue
    }

    public var surfacePermission: String? {
        switch self {
        case .page: return LoomPluginManifest.pagePermission
        case .modal: return LoomPluginManifest.modalPermission
        case .overlay: return LoomPluginManifest.overlayPermission
        default: return nil
        }
    }

    public var requiresGesture: Bool { self == .page || self == .modal }

    public static func from(eventKind: TelegramEventKind) -> LoomPluginPoint {
        switch eventKind {
        case .newMessage: return .newMessage
        case .edit: return .messageEdit
        case .delete: return .messageDelete
        case .reaction: return .reaction
        case .readState: return .readState
        case .typing: return .typing
        case .chatListChange: return .chatListChange
        case .call: return .call
        case .storyPosted: return .storyPosted
        }
    }
}

public struct LoomPluginManifest: Codable, Equatable {
    static let installedIndex = CodingUserInfoKey(rawValue: "LoomPluginInstalledIndex")!

    public struct Permission: Codable, Equatable {
        public let id: String
        public let required: Bool
        public let reason: String

        var reasonKey: String { "Permission." + id }

        public init(id: String, required: Bool, reason: String) {
            self.id = id
            self.required = required
            self.reason = reason
        }

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let id = try fields.decode(String.self, forKey: .id)
            guard let reason = try? fields.decode(String.self, forKey: .reason), LoomPluginManifest.display(reason, limit: 400) else {
                throw LoomPluginError.invalid("Permission \(id) needs a non-empty reason of at most 400 bytes")
            }
            let required = try? fields.decode(Bool.self, forKey: .required)
            guard required != nil || (decoder.userInfo[LoomPluginManifest.installedIndex] as? Bool == true && !fields.contains(.required)) else {
                throw LoomPluginError.invalid("Permission \(id) must specify required as true or false")
            }
            self.init(id: id, required: required ?? false, reason: reason)
        }
    }

    public struct Entry: Codable, Equatable {
        public let id: String
        public let point: LoomPluginPoint
        public let document: String
        public let title: String
        public let trigger: String?
        public let interval: Int?
        public let filter: String?
        public let size: LoomPluginWidgetSize?
        public let target: String?

        public init(id: String, point: LoomPluginPoint, document: String, title: String,
                    trigger: String? = nil, interval: Int? = nil, filter: String? = nil,
                    size: LoomPluginWidgetSize? = nil, target: String? = nil) {
            self.id = id
            self.point = point
            self.document = document
            self.title = title
            self.trigger = trigger
            self.interval = interval
            self.filter = filter
            self.size = size
            self.target = target
        }

        public var overlayTarget: LoomPluginOverlayTarget? { target.flatMap(LoomPluginOverlayTarget.init) }
    }

    public let format: Int
    public let id: String
    public let name: String
    public let version: LoomPluginVersion
    public let author: String
    public let minimumEngineVersion: LoomPluginVersion
    public let documents: [String: String]
    public let permissions: [Permission]
    public let extensions: [Entry]
    public let assetHashes: [String: String]?

    public var requestedGrants: Set<String> { Set(permissions.map(\.id)) }
    public var messageEntry: Entry? { extensions.first { $0.point == .message } }
    public var messageDocument: String? { messageEntry.flatMap { documents[$0.document] } }
    public var requiredGrants: Set<String> { Set(permissions.filter(\.required).map(\.id)) }
    public var networkAllowlist: [String] { permissions.filter { $0.id.hasPrefix("network:") }.map { String($0.id.dropFirst(8)) } }
    public var linkAllowlist: [String] { permissions.filter { $0.id.hasPrefix("links:") }.map { String($0.id.dropFirst(6)) } }

    public init(
        format: Int,
        id: String,
        name: String,
        version: LoomPluginVersion,
        author: String,
        minimumEngineVersion: LoomPluginVersion,
        documents: [String: String],
        permissions: [Permission],
        extensions: [Entry],
        assetHashes: [String: String]? = nil
    ) {
        self.format = format
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.minimumEngineVersion = minimumEngineVersion
        self.documents = documents
        self.permissions = permissions
        self.extensions = extensions
        self.assetHashes = assetHashes
    }

    static let modelAssetsPermission = "assets.3d"
    static let audioPermission = "audio"
    public static let pagePermission = "ui.page"
    public static let modalPermission = "ui.modal"
    public static let overlayPermission = "ui.overlay"

    private enum LegacyKeys: String, CodingKey { case networkAllowlist, linkAllowlist }

    public func validate(engine: LoomPluginVersion = .initial) throws {
        guard format == 1, minimumEngineVersion <= engine else {
            throw LoomPluginError.invalid("This plugin requires a different Loom plugin engine version")
        }
        let labels = id.split(separator: ".", omittingEmptySubsequences: false)
        guard id.utf8.count <= 100, labels.count >= 2, labels.allSatisfy({ Self.identifier(String($0)) }),
              Self.display(name, limit: 100), Self.display(author, limit: 100) else {
            throw LoomPluginError.invalid("Invalid plugin identity")
        }
        guard (1...LoomPluginLimits.documents).contains(documents.count), (1...LoomPluginLimits.extensions).contains(extensions.count),
              Set(documents.values).count == documents.count,
              documents.allSatisfy({ Self.identifier($0.key) && $0.value.hasPrefix("documents/") && $0.value.hasSuffix(".loom") && Self.path($0.value) }) else {
            throw LoomPluginError.invalid("Invalid entry documents")
        }
        let known = TelegramReadLibrary.allPermissions.union(["store", "notifications", "clipboard", Self.modelAssetsPermission, Self.audioPermission, Self.pagePermission, Self.modalPermission, Self.overlayPermission])
        var permissionIDs = Set<String>()
        for permission in permissions {
            let id = permission.id
            let scope = String(id.split(separator: ":", maxSplits: 1).last ?? "")
            let validNetwork = id.hasPrefix("network:") && Self.domain(scope)
            let validLink = id.hasPrefix("links:") && (scope == "*" || scope == "telegram" || Self.domain(scope))
            guard known.contains(id) || validNetwork || validLink else {
                throw LoomPluginError.invalid("Unknown permission or invalid destination: \(id)")
            }
            guard permissionIDs.insert(id).inserted else { throw LoomPluginError.invalid("Repeated permission: \(id)") }
            guard Self.display(permission.reason, limit: 400) else {
                throw LoomPluginError.invalid("Permission \(id) needs a non-empty reason of at most 400 bytes")
            }
        }
        guard networkAllowlist.count <= 16, linkAllowlist.count <= 16 else {
            throw LoomPluginError.invalid("Declare at most 16 network domains and 16 link destinations")
        }
        if let assetHashes {
            let allowedAssets: Set<String> = ["png", "jpg", "jpeg", "usdz", "obj", "glb", "gltf", "wav", "caf", "m4a", "aac"]
            guard assetHashes.count <= 64,
                  assetHashes.allSatisfy({ path, digest in
                      path.hasPrefix("assets/") && Self.path(path) &&
                      allowedAssets.contains((path as NSString).pathExtension) &&
                      Self.sha256Hex(digest)
                  }) else {
                throw LoomPluginError.invalid("Invalid asset integrity hash entry")
            }
        }
        var ids = Set<String>()
        var routes = Set<String>()
        for entry in extensions {
            guard Self.identifier(entry.id), ids.insert(entry.id).inserted, documents[entry.document] != nil,
                  Self.display(entry.title, limit: entry.point == .chatListBadge ? 24 : 80) else {
                throw LoomPluginError.invalid("Invalid extension entry: \(entry.id)")
            }
            switch entry.point {
            case .link, .command:
                guard let trigger = entry.trigger, Self.identifier(trigger), routes.insert(entry.point.rawValue + ":" + trigger).inserted else {
                    throw LoomPluginError.invalid("Invalid or duplicate link or command trigger")
                }
            default:
                guard entry.trigger == nil else { throw LoomPluginError.invalid("Unexpected trigger") }
            }
            if entry.point == .timer {
                guard let interval = entry.interval, (60...86_400).contains(interval) else {
                    throw LoomPluginError.invalid("Timer interval must be 60–86400 seconds")
                }
            } else if entry.interval != nil {
                throw LoomPluginError.invalid("Unexpected timer interval")
            }
            if let filter = entry.filter {
                switch entry.point {
                case .newMessage:
                    guard TelegramEventFilter.messageFilters.contains(filter) else {
                        throw LoomPluginError.invalid("Invalid newMessage filter: \(filter)")
                    }
                case .call:
                    guard TelegramEventFilter.callScopes.contains(filter) else {
                        throw LoomPluginError.invalid("Invalid call filter: \(filter)")
                    }
                case .chatListChange:
                    guard filter == "root" || filter == "archive" else {
                        throw LoomPluginError.invalid("Invalid chatListChange filter: \(filter)")
                    }
                default:
                    throw LoomPluginError.invalid("Unexpected event filter on \(entry.point.rawValue)")
                }
            }
            if entry.point == .overlay, extensions.filter({ $0.point == .overlay }).count > LoomPluginLimits.overlayEntries {
                throw LoomPluginError.invalid("Declare at most \(LoomPluginLimits.overlayEntries) overlay entries")
            }
            if entry.point == .message, extensions.filter({ $0.point == .message }).count > 1 {
                throw LoomPluginError.invalid("Declare at most one message entry")
            }
            if entry.size != nil, entry.point != .widget {
                throw LoomPluginError.invalid("Unexpected widget size on \(entry.point.rawValue)")
            }
            if entry.point == .overlay {
                guard entry.overlayTarget != nil else {
                    throw LoomPluginError.invalid("Overlay \(entry.id) needs a target: window, leftColumn, rightColumn, chatList, chat, profile or screen:<screen id>")
                }
            } else if entry.target != nil {
                throw LoomPluginError.invalid("Unexpected overlay target on \(entry.point.rawValue)")
            }
            if let required = entry.point.requiredEventPermission, !requestedGrants.contains(required) {
                throw LoomPluginError.invalid("\(entry.point.rawValue) handlers require \(required)")
            }
            if let required = entry.point.surfacePermission, !requestedGrants.contains(required) {
                throw LoomPluginError.invalid("\(entry.point.rawValue) entries require \(required)")
            }
        }
    }

    static func identifier(_ string: String) -> Bool {
        let bytes = string.utf8
        guard (1...48).contains(bytes.count), let first = bytes.first, (97...122).contains(first) else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }

    static func path(_ string: String) -> Bool {
        LoomAssetArchivePayload.validPath(string)
    }

    static func domain(_ string: String) -> Bool {
        let labels = string.split(separator: ".", omittingEmptySubsequences: false)
        guard string.utf8.count <= 253, labels.count >= 2, let tld = labels.last,
              tld.utf8.first.map({ (97...122).contains($0) }) == true,
              !["local", "localhost", "internal", "test", "invalid", "home", "lan"].contains(tld) else { return false }
        return labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-") &&
            label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    static func display(_ value: String, limit: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= limit &&
        value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    static func multilineDisplay(_ value: String, limit: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= limit &&
        value.unicodeScalars.allSatisfy { $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }
    }

    static func sha256Hex(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

extension LoomPluginManifest {
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        format = try fields.decode(Int.self, forKey: .format)
        id = try fields.decode(String.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        version = try fields.decode(LoomPluginVersion.self, forKey: .version)
        author = try fields.decode(String.self, forKey: .author)
        minimumEngineVersion = try fields.decode(LoomPluginVersion.self, forKey: .minimumEngineVersion)
        documents = try fields.decode([String: String].self, forKey: .documents)
        extensions = try fields.decode([Entry].self, forKey: .extensions)
        assetHashes = try fields.decodeIfPresent([String: String].self, forKey: .assetHashes)
        let entries = try fields.decode([Permission].self, forKey: .permissions)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let network = try legacy.decodeIfPresent([String].self, forKey: .networkAllowlist) ?? []
        let links = try legacy.decodeIfPresent([String].self, forKey: .linkAllowlist) ?? []
        if decoder.userInfo[Self.installedIndex] as? Bool == true {
            permissions = entries.flatMap { permission in
                let destinations: [String]
                switch permission.id {
                case "network": destinations = network
                case "links": destinations = links
                default: return [permission]
                }
                return destinations.map { Permission(id: permission.id + ":" + $0, required: false, reason: permission.reason) }
            }
        } else {
            guard network.isEmpty, links.isEmpty else {
                throw LoomPluginError.invalid("Declare each network domain and link destination as a permission with its own required flag and reason")
            }
            permissions = entries
        }
    }
}
