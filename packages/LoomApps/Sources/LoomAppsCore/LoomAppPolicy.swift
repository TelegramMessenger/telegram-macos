import LoomApp
import LoomStore
import LoomTelegramAPI
import TelegramRust

public enum LoomAppRequest: Equatable { case read(TelegramReadSource), write(TelegramWriteOperation), openChat }
public enum LoomAppDecision: Equatable { case allow(LoomAppRequest), deny(String) }

public struct LoomAppPolicy: Equatable {
    public static let openChatFunction = "plugin.openChat"
    public static let maximumSubscriptions = 16
    public static let maximumPendingCalls = 8
    public static let maximumArguments = 8
    public static let maximumEmitBytes = 2 << 20
    private static let kindCodes = Dictionary(uniqueKeysWithValues: TelegramReadParameter.Kind.allCases.enumerated().map { ($1, UInt8($0)) })
    private static let denials = ["unknownFunction", "permissionDenied", "invalidArguments", "readsUseSubscribe"]

    public let grants: Set<String>

    public init(grants: Set<String>) { self.grants = Self.filterGrants(Array(grants)) }
    public init(manifest: LoomAppManifest, approved: Set<String>) { self.grants = Self.filterGrants(manifest.permissions, Array(approved)) }
    public var readPermissions: Set<TelegramReadPermission> { Set(grants.map(TelegramReadPermission.init(rawValue:))) }

    public func subscribe(_ name: String, arguments: [Value]) -> LoomAppDecision {
        let source = TelegramReadSource(rawValue: name)
        return decide(4, arguments, { input in
            input.append(strings: source.map { [$0.permission.rawValue] } ?? [])
            for p in source?.parameters ?? [] { input.append(contentsOf: [Self.kindCodes[p.kind] ?? 255, (p.omittable ? 1 : 0) | (p.nullable ? 2 : 0)]) }
        }) { $0 == 0 ? source.map(LoomAppRequest.read) : nil }
    }

    public func call(_ name: String, arguments: [Value]) -> LoomAppDecision {
        let operation = TelegramWriteOperation(rawValue: name)
        let accepted = operation.map { ($0 == .undo ? TelegramWritePermission.all : $0.acceptedPermissions).map(\.rawValue) }
        return decide(5, arguments, { input in
            input.append(strings: [name] + (accepted ?? []))
            input.append(accepted != nil ? 1 : (TelegramReadSource(rawValue: name) != nil ? 2 : 0))
        }) { $0 == 0 ? .openChat : ($0 == 1 ? operation.map(LoomAppRequest.write) : nil) }
    }

    private func decide(_ op: UInt64, _ arguments: [Value], _ body: (inout [UInt8]) -> Void, allow: (UInt8) -> LoomAppRequest?) -> LoomAppDecision {
        var input: [UInt8] = []
        input.append(strings: Array(grants))
        input.append(littleEndian: UInt32(arguments.count))
        let encoded = arguments.contains(where: Self.hasSpans) ? nil : LoomStoreCodec.encode(.list(arguments))
        input.append(counted: encoded.map(Array.init) ?? [])
        body(&input)
        var out: [UInt8] = [4]
        let tag = telegram_loom_app_id(op, input, input.count, &out, 1) == TELEGRAM_RUST_DONE ? out[0] : 4
        if let request = allow(tag) { return .allow(request) }
        let index = Int(tag) - 2
        return .deny(Self.denials.indices.contains(index) ? Self.denials[index] : "invalidArguments")
    }

    private static func hasSpans(_ value: Value) -> Bool {
        if case .spans = value { return true }
        if case let .list(items) = value { return items.contains(where: hasSpans) }
        return false
    }

    private static func filterGrants(_ lists: [String]...) -> Set<String> {
        var input: [UInt8] = [UInt8(lists.count)]
        for list in lists { input.append(strings: list) }
        input.append(contentsOf: LoomAppManifest.permissionBytes)
        guard let bytes = LoomAppManifest.answer(3, input), !bytes.isEmpty else { return [] }
        return Set(bytes.split(separator: 0).map { String(decoding: $0, as: UTF8.self) })
    }
}
