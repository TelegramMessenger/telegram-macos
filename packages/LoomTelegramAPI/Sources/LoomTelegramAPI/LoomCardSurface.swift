import LoomCore

public enum LoomCardCommand {
    public enum Destination: String { case share, save, copy }
    case export(Destination), animate(String), pan(Double, Double, Bool)
    case link(String, Int?, Double?, Bool)

    static func decode(_ name: String, _ args: [Value]) -> Self? {
        var decoder = AppDataDecoder(args)
        switch name {
        case "app.exportCard":
            guard args.count == 1, let value = decoder.value().asString, let target = Destination(rawValue: value) else { return nil }
            return .export(target)
        case "app.animateCard":
            guard args.count == 1, let name = decoder.value().asString, name.utf8.count <= 128 else { return nil }
            return .animate(name)
        case "app.panCard":
            guard args.count == 3, let x = decoder.value().asFiniteDouble, let y = decoder.value().asFiniteDouble, case let .bool(end) = decoder.value() else { return nil }
            return .pan(x, y, end)
        case "app.setCardLink":
            let (link, position, duration, flag) = (decoder.value(), decoder.value(), decoder.value(), decoder.value())
            guard args.count == 4, let url = link.asString, url.utf8.count <= 8192, case let .bool(exempt) = flag,
                  position == .null || (position.asInt ?? -1) >= 0, duration == .null || (duration.asFiniteDouble ?? -1) >= 0 else { return nil }
            return .link(url, position.asInt, duration.asFiniteDouble, exempt)
        default: return nil
        }
    }

    public static func install(_ libraries: LoomLibraries, surface: any LoomCardSurface) {
        for name in ["app.exportCard", "app.animateCard", "app.panCard", "app.setCardLink"] {
            libraries.implementAction(name) { args, call in
                if let command = decode(name, args) { surface.apply(command, call) }
            }
        }
        libraries.implementSource("app.cardSurface") { _, call, emit in surface.observe(call, emit) }
        libraries.implementSource("app.cardBadge") { _, _, emit in surface.badge(emit) }
    }
}

public protocol LoomCardSurface: AnyObject {
    func observe(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void
    func badge(_ emit: @escaping (Value) -> Void) -> () -> Void
    func apply(_ command: LoomCardCommand, _ call: LoomCall)
}
