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
        return decide(4, arguments, { Self.appendRead(source, to: &$0) }) { $0 == 0 ? source.map(LoomAppRequest.read) : nil }
    }

    public func call(_ name: String, arguments: [Value]) -> LoomAppDecision {
        let operation = TelegramWriteOperation(rawValue: name)
        return decide(5, arguments, { Self.appendCall(name, operation: operation, includeName: true, to: &$0) }) { $0 == 0 ? .openChat : ($0 == 1 ? operation.map(LoomAppRequest.write) : nil) }
    }

    public static func openSession(_ manifest: LoomAppManifest, approved: Set<String>) -> UInt64 {
        var input = LoomAppManifest.pack(manifest.id, manifest.title, manifest.permissions, manifest.width, manifest.height)
        input.append(strings: Array(approved))
        input.append(counted: LoomAppManifest.permissionBytes)
        guard let handle = telegram_loom_app_manifest(6, input, input.count).object else { preconditionFailure() }
        return handle
    }

    public static func appendTarget(for frame: LoomAppFrame, to input: inout [UInt8]) {
        guard let name = frame.string("name") else { return }
        if frame.message == .subscribe { appendRead(TelegramReadSource(rawValue: name), to: &input) }
        else if frame.message == .call { appendCall(name, operation: TelegramWriteOperation(rawValue: name), includeName: false, to: &input) }
    }

    private static func appendRead(_ source: TelegramReadSource?, to input: inout [UInt8]) {
        input.append(strings: source.map { [$0.permission.rawValue] } ?? [])
        for p in source?.parameters ?? [] { input.append(contentsOf: [kindCodes[p.kind] ?? 255, (p.omittable ? 1 : 0) | (p.nullable ? 2 : 0)]) }
    }

    private static func appendCall(_ name: String, operation: TelegramWriteOperation?, includeName: Bool, to input: inout [UInt8]) {
        let accepted = operation.map { ($0 == .undo ? TelegramWritePermission.all : $0.acceptedPermissions).map(\.rawValue) }
        input.append(strings: (includeName ? [name] : []) + (accepted ?? []))
        input.append(accepted != nil ? 1 : (TelegramReadSource(rawValue: name) != nil ? 2 : 0))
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
