import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TGUIKit

public func SessionModalController(context: any AccountContextProtocol, session: RecentAccountSession) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    return LoomScreens.make(
        .bundled(id: "sessions.session", bundle: .module),
        environment: environment,
        account: context,
        state: ["current": .bool(session.isCurrent)],
        libraries: SessionModalLoomLibrary.make(context: context, session: session),
        meta: session.isCurrent ? ["buttonHeight": .int(50)] : [:]
    ) as? ModalViewController
}
