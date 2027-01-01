import LoomApp

public enum LoomCardCommand {
    public enum Destination: String { case share, save, copy }
    case export(Destination, link: String, card: LoomRecord), refreshPicker, pan(Double, Double, Bool)

    public static let actions = ["app.exportCard", "app.refreshCardPicker", "app.panCard"]

    public static func decode(_ name: String, _ args: [Value]) -> Self? {
        var decoder = AppDataDecoder(args)
        switch name {
        case "app.exportCard":
            guard args.count == 3, let target = decoder.value().asString.flatMap(Destination.init(rawValue:)), let link = decoder.value().asString, !link.isEmpty, link.utf8.count <= 8192,
                  case let .record(card) = decoder.value(), let ink = card["ink"]?.asString, ink.utf8.count <= 9,
                  let shape = card["shape"]?.asList, !shape.isEmpty, shape.count <= 16,
                  shape.allSatisfy({ $0.asString.map { !$0.isEmpty && $0.utf8.count <= 65536 } ?? false }),
                  let logo = card["logo"]?.asFiniteDouble, (0 ... 200).contains(logo), isLine(card["line"] ?? .null) else { return nil }
            return .export(target, link: link, card: card)
        case "app.refreshCardPicker":
            return args.isEmpty ? .refreshPicker : nil
        case "app.panCard":
            guard args.count == 3, let x = decoder.value().asFiniteDouble, let y = decoder.value().asFiniteDouble, case let .bool(end) = decoder.value() else { return nil }
            return .pan(x, y, end)
        default: return nil
        }
    }

    private static func isLine(_ value: Value) -> Bool {
        guard case let .record(line) = value else { return value.isNull }
        return line.count <= 16 && line.values.allSatisfy { $0.asString.map { $0.utf8.count <= 256 } ?? ($0.asFiniteDouble.map { abs($0) <= 1000 } ?? false) }
    }
}
