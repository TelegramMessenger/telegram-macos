import LoomApp

public enum LoomCardCommand {
    public enum Destination: String { case share, save, copy }
    case export(Destination), refreshPicker, pan(Double, Double, Bool), link(String)

    public static let actions = ["app.exportCard", "app.refreshCardPicker", "app.panCard", "app.setCardLink"]

    public static func decode(_ name: String, _ args: [Value]) -> Self? {
        var decoder = AppDataDecoder(args)
        switch name {
        case "app.exportCard":
            guard args.count == 1, let value = decoder.value().asString, let target = Destination(rawValue: value) else { return nil }
            return .export(target)
        case "app.refreshCardPicker":
            return args.isEmpty ? .refreshPicker : nil
        case "app.panCard":
            guard args.count == 3, let x = decoder.value().asFiniteDouble, let y = decoder.value().asFiniteDouble, case let .bool(end) = decoder.value() else { return nil }
            return .pan(x, y, end)
        case "app.setCardLink":
            guard args.count == 1, let url = decoder.value().asString, url.utf8.count <= 8192 else { return nil }
            return .link(url)
        default: return nil
        }
    }
}
