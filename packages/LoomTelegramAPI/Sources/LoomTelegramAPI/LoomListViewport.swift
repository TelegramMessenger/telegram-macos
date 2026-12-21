import LoomCore

public final class LoomDialogWindow {
    public enum Move {
        case topics(peer: Int64, threads: [Int64])
        case chat(folder: Int32?, archived: Bool, peer: Int64, anchor: Int64?, after: Bool)
    }

    public var observe: (@escaping (Value) -> Void) -> () -> Void = { _ in {} }
    public var page: (Bool) -> Void = { _ in }
    public var move: (Int, Int) -> Move? = { _, _ in nil }
    public var cancel: (() -> Void)? { willSet { cancel?() } }

    public init() {}
    deinit { cancel?() }
}

public enum LoomListCommand {
    public enum Target: String { case open, menu, story, preview, miniApp, community, topic }
    case activate(String, Target), menu(Value, Bool), drop(String, [String], String)

    static func decode(_ name: String, _ args: [Value]) -> Self? {
        var decoder = AppDataDecoder(args)
        switch name {
        case "app.activateRow":
            guard args.count == 2, let key = decoder.value().asString, let target = Target(rawValue: decoder.value().text) else { return nil }
            return .activate(key, target)
        case "app.rowMenuChoice":
            guard args.count == 2, case let .bool(hover)? = args.last else { return nil }
            return .menu(decoder.value(), hover)
        case "app.dropOnRow":
            guard args.count == 3, let key = decoder.value().asString, let files = decoder.value().asList, let board = decoder.value().asString else { return nil }
            return .drop(key, files.compactMap(\.asString), board)
        default: return nil
        }
    }

    public static func install(_ libraries: LoomLibraries, perform: @escaping (Self) -> Void) {
        for action in ["app.activateRow", "app.rowMenuChoice", "app.dropOnRow"] {
            libraries.implementAction(action) { args, _ in
                if let command = decode(action, args) { perform(command) }
            }
        }
    }

    public static func content(_ libraries: LoomLibraries, render: @escaping (String, Int, Double) -> Value) {
        libraries.implement("app.rowContent") { args in
            var decoder = AppDataDecoder(args)
            guard args.count == 3, let key = decoder.value().asString, let token = decoder.value().asInt,
                  let width = decoder.value().asFiniteDouble, width > 0 else { return .null }
            return render(key, token, width)
        }
    }
}
