import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public func JoinGroupCallController(context: any AccountContextProtocol, summary: GroupCallSummary, reference: InternalGroupCallReference) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let participants = summary.topParticipants.compactMap { $0.peer }
    return LoomScreens.make(
        .bundled(id: "calls.joinconference", bundle: .module),
        environment: environment,
        account: context,
        state: JoinGroupCallLoomLibrary.state(context: context, participants: participants),
        libraries: JoinGroupCallLoomLibrary.make(context: context, summary: summary, reference: reference),
        images: JoinGroupCallLoomLibrary.images(context: context, participants: participants),
        buttonTheme: JoinGroupCallLoomLibrary.buttonTheme
    ) as? ModalViewController
}
