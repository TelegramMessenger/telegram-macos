import LoomCore

final class EditableClipboardRouting {
    private enum Action: String {
        case checkImage, importRich, importImage, importPaste, plain, native, handled, rejected
    }

    private static let document = EditableLoom.document("input.editable.clipboard")

    private let runtime: LoomRuntime

    init?() {
        guard let document = Self.document else { return nil }
        runtime = LoomRuntime(document: document, trust: .app)
    }

    func handle(pasteCommand: Bool, hasRichType: Bool, offerImport: (() -> Bool)?,
                checkImage: () -> Bool, insertPlain: () -> Void) -> Bool? {
        var action = resolve("begin", [.bool(pasteCommand), .bool(hasRichType), .bool(offerImport != nil)])
        for _ in 0..<3 {
            switch action {
            case .checkImage:
                action = resolve("imageAvailable", [.bool(checkImage())])
            case .importRich, .importImage, .importPaste:
                action = resolve("importerReturned", [.string(action.rawValue), .bool(offerImport?() == true)])
            case .plain:
                insertPlain()
                return true
            case .native:
                return nil
            case .handled:
                return true
            case .rejected:
                return false
            }
        }
        return false
    }

    private func resolve(_ handler: String, _ facts: [Value]) -> Action {
        guard runtime.handle(handler, facts), let value = runtime.value(of: "action")?.asString else { return .rejected }
        return Action(rawValue: value) ?? .rejected
    }
}
