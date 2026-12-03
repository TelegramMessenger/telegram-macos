import Cocoa
import TGUIKit
import Postbox
import TelegramContext
import InputDataUI
import LoomCore

public enum DateSelectorMode {
    public struct Action {
        public var string: String
        public var callback: () -> Void
        public init(string: String, callback: @escaping () -> Void) {
            self.string = string
            self.callback = callback
        }
    }
    case schedule(PeerId)
    case date(title: String, doneTitle: String)
    case dateAction(title: String, done: (Date) -> String, action: Action)
}

public func DateSelectorModalController(context: any AccountContextProtocol, defaultDate: Date = Date(timeIntervalSince1970: Date().timeIntervalSince1970 + 1 * 60 * 60), repeatPeriod: Int32? = nil, mode: DateSelectorMode, selectedAt: @escaping (Date, Int32?) -> Void, infoText: String? = nil, cancelled: @escaping () -> Void = {}, dismissed: @escaping () -> Void = {}) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = DateSelectorLoomLibrary(context: context, mode: mode, defaultDate: defaultDate, repeatPeriod: repeatPeriod, infoText: infoText, selectedAt: selectedAt, cancelled: cancelled, dismissed: dismissed)
    return LoomScreens.make(
        .bundled(id: "app.date_picker", bundle: .module),
        environment: environment,
        account: context,
        title: session.title,
        buttonTitle: session.buttonTitle,
        state: session.state,
        libraries: session.libraries,
        meta: session.meta,
        onResult: session.finish,
        onClose: session.closed
    ) as? ModalViewController
}
