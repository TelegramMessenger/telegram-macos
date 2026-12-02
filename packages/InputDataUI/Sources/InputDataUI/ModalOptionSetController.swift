import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import LoomCore

public struct ModalOptionSet : Equatable {
    public let title: String
    public let selected: Bool
    public let editable: Bool
    public init(title: String, selected: Bool, editable: Bool) {
        self.title = title
        self.selected = selected
        self.editable = editable
    }
}
public enum ModalOptionSetResult {
    case selected
    case none
}

public func ModalOptionSetController(context: (any AccountContextProtocol)?, options: [ModalOptionSet], selectOne: Bool = false, actionText: (String, NSColor), desc: String? = nil, header: String? = nil, title: String, result: @escaping ([ModalOptionSetResult]) -> Void, presentation: TelegramPresentationTheme = theme) -> ModalViewController {
    precondition(!title.isEmpty)
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else {
        return ModalViewController()
    }
    return LoomScreens.make(
        .bundled(id: "input.options", bundle: .module),
        environment: environment,
        account: context,
        title: title,
        buttonTitle: actionText.0,
        state: [
            "options": .list(options.map { .record(["title": .string($0.title), "editable": .bool($0.editable)]) }),
            "selection": .list(options.map { .bool($0.selected) }),
            "selectOne": .bool(selectOne),
            "heading": header.map(Value.string) ?? .null,
            "description": desc.map(Value.string) ?? .null,
        ],
        modal: { OptionSetLoomModal($0, interactions: $1, size: $2, presentation: presentation) },
        buttonTheme: { .init(presentation: presentation) },
        onResult: { [count = options.count] value in
            guard let selection = value.asList, selection.count == count else { return }
            result(selection.map { $0 == .bool(true) ? .selected : .none })
        }
    ) as? ModalViewController ?? ModalViewController()
}

private final class OptionSetLoomModal: LoomModalController {
    private let optionTheme: ModalViewController.Theme
    override var modalTheme: ModalViewController.Theme { optionTheme }

    init(_ screen: LoomScreenController, interactions: ModalInteractions?, size: NSSize, presentation: TelegramPresentationTheme) {
        optionTheme = .init(presentation: presentation)
        super.init(screen, modalInteractions: interactions, size: size)
    }
}
