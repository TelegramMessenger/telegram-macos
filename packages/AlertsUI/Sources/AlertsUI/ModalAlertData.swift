import Cocoa
import CoreText
import Foundation
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public struct ModalAlertData: Equatable {
    public struct Layout: Equatable {
        public let horizontalInset: CGFloat
        public let usesFullHeaderInset: Bool

        public init(horizontalInset: CGFloat, usesFullHeaderInset: Bool = false) {
            self.horizontalInset = horizontalInset
            self.usesFullHeaderInset = usesFullHeaderInset
        }
    }

    public struct Header: Equatable {
        enum Content {
            case row((NSSize, AnyHashable, TelegramPresentationTheme) -> AnyObject)
            case ownershipTransfer(OwnershipTransferLoomLibrary.Peers)
            case loom(LoomRegion)
        }

        public var id: AnyHashable
        let content: Content

        public static func == (lhs: Header, rhs: Header) -> Bool {
            lhs.id == rhs.id
        }

        public init(id: AnyHashable, value: @escaping (NSSize, AnyHashable, TelegramPresentationTheme) -> AnyObject) {
            self.id = id
            self.content = .row(value)
        }

        public init(id: AnyHashable, context: any AccountContextProtocol, fromPeer: Peer, toPeer: Peer) {
            self.id = id
            self.content = .ownershipTransfer(.init(context: context, from: fromPeer, to: toPeer))
        }

        public init(id: AnyHashable, loom region: LoomRegion) {
            self.id = id
            self.content = .loom(region)
        }
    }

    public struct Footer: Equatable {
        enum Content {
            case row((NSSize, AnyHashable, TelegramPresentationTheme, @escaping () -> Void) -> AnyObject)
            case loom(LoomRegion)
        }

        public var id: AnyHashable
        let content: Content

        public static func == (lhs: Footer, rhs: Footer) -> Bool {
            return lhs.id == rhs.id
        }

        public init(id: AnyHashable, value: @escaping (NSSize, AnyHashable, TelegramPresentationTheme, @escaping () -> Void) -> AnyObject) {
            self.id = id
            self.content = .row(value)
        }

        public init(id: AnyHashable, loom region: LoomRegion) {
            self.id = id
            self.content = .loom(region)
        }
    }

    public struct FooterNote: Equatable {
        public let text: NSAttributedString
        public let top: CGFloat
        public let bottom: CGFloat
        public let alignment: NSTextAlignment

        public init(text: NSAttributedString, top: CGFloat, bottom: CGFloat, alignment: NSTextAlignment = .center) {
            self.text = text
            self.top = top
            self.bottom = bottom
            self.alignment = alignment
        }

        public init(text: NSAttributedString, verticalInset: CGFloat) {
            self.init(text: text, top: verticalInset, bottom: verticalInset)
        }
    }

    public struct Field: Equatable {
        public var id: AnyHashable
        public var context: any AccountContextProtocol
        public var placeholder: String
        public var limit: Int
        public var emoji: Bool
        public var transforms: Bool
        public var text: String
        public var entities: Value
        public var update: (String, Value) -> Void

        public static func == (lhs: Field, rhs: Field) -> Bool {
            return lhs.id == rhs.id
        }

        public init(id: AnyHashable, context: any AccountContextProtocol, placeholder: String, limit: Int, emoji: Bool = false, transforms: Bool = false, text: String = "", entities: Value = .list([]), update: @escaping (String, Value) -> Void) {
            self.id = id
            self.context = context
            self.placeholder = placeholder
            self.limit = limit
            self.emoji = emoji
            self.transforms = transforms
            self.text = text
            self.entities = entities
            self.update = update
        }
    }

    public enum Mode: Equatable {
        case alert
        case confirm(text: String, isThird: Bool)
    }

    public struct Description: Equatable {
        public var string: String
        public var onlyWhenEnabled: Bool

        public init(string: String, onlyWhenEnabled: Bool) {
            self.string = string
            self.onlyWhenEnabled = onlyWhenEnabled
        }
    }

    public struct Option: Equatable {
        public var string: String
        public var isSelected: Bool
        public var mandatory: Bool = false
        public var uncheckEverything: Bool = false

        public init(string: String, isSelected: Bool, mandatory: Bool = false, uncheckEverything: Bool = false) {
            self.string = string
            self.isSelected = isSelected
            self.mandatory = mandatory
            self.uncheckEverything = uncheckEverything
        }
    }

    public var title: String?
    public var info: String
    public var attributedInfo: NSAttributedString?
    public var infoEmphasisFont: NSFont = .medium(.text)
    public var description: Description? = nil
    public var ok: String = L.modal.ok
    public var options: [Option] = []
    public var mode: Mode = .alert

    public var disclaimer: String?

    public var header: Header?
    public var footer: Footer?
    public var footer1: Footer?
    public var footerNote: FooterNote?
    public var footerField: Field?
    public var footer1Field: Field?

    public var alignment: NSTextAlignment = .center
    public var width: CGFloat? = nil
    public var showCloseButton: Bool = false
    public var backgroundColor: NSColor?
    public var stacksButtons: Bool = false
    public var usesExactWidePrimaryActionWidth: Bool = false
    public var isDestructive: Bool = false
    public var footerBottomInset: CGFloat = 20

    public var hasClose: Bool {
        if showCloseButton {
            return true
        }
        switch mode {
        case .alert:
            return false
        case let .confirm(_, isThird):
            return isThird
        }
    }

    public init(title: String? = nil, info: String, description: Description? = nil, ok: String = translate(key: "Modal.OK", []), options: [Option] = [], mode: Mode = .alert, disclaimer: String? = nil, header: Header? = nil, footer: Footer? = nil, footer1: Footer? = nil, alignment: NSTextAlignment = .center, width: CGFloat? = nil, showCloseButton: Bool = false) {
        self.title = title
        self.info = info
        self.description = description
        self.ok = ok
        self.options = options
        self.mode = mode
        self.disclaimer = disclaimer
        self.header = header
        self.footer = footer
        self.footer1 = footer1
        self.alignment = alignment
        self.width = width
        self.showCloseButton = showCloseButton
    }
}

public struct ModalAlertResult: Equatable {
    public var selected: [Int: Bool] = [:]

    public init(selected: [Int: Bool] = [:]) {
        self.selected = selected
    }
}

private func makeModalAlertController(
    data: ModalAlertData,
    completion: @escaping (ModalAlertResult) -> Void,
    cancel: @escaping () -> Void = {},
    onDeinit: (() -> Void)?,
    presentation: TelegramPresentationTheme,
    layout: ModalAlertData.Layout? = nil,
    takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)? = nil
) -> ModalViewController? {
    AlertsLoomScreens.ensureRegistered()
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    var native: [String: Any] = [
        "data": data,
        "presentation": presentation,
        "completion": completion,
        "cancel": cancel,
    ]
    if let layout {
        native["layout"] = layout
    }
    if let onDeinit {
        native["onDeinit"] = onDeinit
    }
    if let takeNewData {
        native["takeNewData"] = takeNewData
    }
    return LoomScreens.modal("alerts.modal", environment: environment, native: native)
}

public func showModalAlert(for window: Window, data: ModalAlertData, completion: @escaping (ModalAlertResult) -> Void, cancel: @escaping () -> Void = {}, onDeinit: (() -> Void)? = nil, presentation: TelegramPresentationTheme = theme, takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)? = nil) {
    if let controller = makeModalAlertController(data: data, completion: completion, cancel: cancel, onDeinit: onDeinit, presentation: presentation, takeNewData: takeNewData) {
        showModal(with: controller, for: window, animationType: .scaleCenter)
    }
}

public func showDismissableModalAlert(for window: Window, data: ModalAlertData, layout: ModalAlertData.Layout? = nil, presentation: TelegramPresentationTheme = theme, completion: @escaping (ModalAlertResult) -> Void = { _ in }, cancel: @escaping () -> Void = {}, onDeinit: (() -> Void)? = nil) -> () -> Void {
    guard let controller = makeModalAlertController(data: data, completion: completion, cancel: cancel, onDeinit: onDeinit, presentation: presentation, layout: layout) else {
        return {}
    }
    showModal(with: controller, for: window, animationType: .scaleCenter)
    return { [weak controller] in
        controller?.close()
    }
}

public extension LoomLibraries {
    func useFullHeaderConfirmations(fallbackWindow: Window?) {
        if function("ui.confirm", kind: .action) == nil {
            declare(LoomTelegramLibraries.ui)
        }
        implementAction("ui.confirm") { [weak fallbackWindow] args, call in
            guard args.count >= 3 else { return }
            let presentationWindow = ((call.origin as? NSView)?.window as? Window) ?? fallbackWindow ?? (NSApp.keyWindow as? Window) ?? (NSApp.mainWindow as? Window)
            guard let presentationWindow else { return }
            let event = args[0].text
            let title = args[1] == .null ? appName : args[1].text
            let button = args.count > 3 && !args[3].text.isEmpty ? args[3].text : L.alert.ok
            let cancel = args.count > 5 && !args[5].text.isEmpty ? args[5].text : L.alert.cancel
            var data = ModalAlertData(title: title, info: args[2].text, ok: button, mode: .confirm(text: cancel, isThird: false))
            data.isDestructive = args.count > 4 && args[4].isTruthy
            _ = showDismissableModalAlert(for: presentationWindow, data: data, layout: .init(horizontalInset: 0, usesFullHeaderInset: true), completion: { _ in
                call.send(event, [])
            })
        }
    }
}
