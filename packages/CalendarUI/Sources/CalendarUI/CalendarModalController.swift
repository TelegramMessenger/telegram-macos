import Cocoa
import InputDataUI
import Postbox
import TelegramContext
import TGUIKit

public func calendarModalController(context: any AccountContextProtocol, peerId: PeerId?, current: Date, select: @escaping (Date) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = CalendarModalLoomLibrary.make(context: context, peerId: peerId)
    let controller = LoomScreens.make(
        .bundled(id: "calendar.modal", bundle: .module),
        environment: environment,
        account: context,
        state: CalendarModalLoomLibrary.initialState(current: current, peerId: peerId, scale: context.window.backingScaleFactor),
        libraries: session.libraries,
        images: session.images,
        onResult: CalendarModalLoomLibrary.onSelection(select)
    ) as? LoomModalController
    if let controller { installCalendarDayFocus(controller.screen) }
    return controller
}
