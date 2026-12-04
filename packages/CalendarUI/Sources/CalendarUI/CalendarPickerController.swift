import Cocoa
import InputDataUI
import TelegramContext
import TGUIKit

public struct CalendarPickerOptions {
    public var height: CGFloat = 300
    public var modalHeight: CGFloat?
    public var onlyFuture = false
    public var limitedBy: Date?
    public var lowYear = 2013
    public var canBeNoYear = false
    public var autoclose = true

    public init(height: CGFloat = 300, modalHeight: CGFloat? = nil, onlyFuture: Bool = false, limitedBy: Date? = nil, lowYear: Int = 2013, canBeNoYear: Bool = false, autoclose: Bool = true) {
        self.height = height
        self.modalHeight = modalHeight
        self.onlyFuture = onlyFuture
        self.limitedBy = limitedBy
        self.lowYear = lowYear
        self.canBeNoYear = canBeNoYear
        self.autoclose = autoclose
    }
}

public func calendarPickerController(context: any AccountContextProtocol, current: Date = Date(), options: CalendarPickerOptions = .init(), select: @escaping (Date) -> Void) -> ViewController? {
    guard let session = CalendarPickerLoomLibrary.make(context: context, current: current, options: options) else { return nil }
    let controller = makeCalendarPicker(context: context, session: session, select: select)
    session.attach(controller)
    return controller
}

private func makeCalendarPicker(context: any AccountContextProtocol, session: CalendarPickerLoomLibrary, select: @escaping (Date) -> Void) -> ViewController? {
    LoomScreens.make(.bundled(id: "calendar.picker", bundle: .module), environment: session.environment, account: context, state: session.state, libraries: session.libraries, meta: session.meta, onResult: session.selectionHandler(select))
}
