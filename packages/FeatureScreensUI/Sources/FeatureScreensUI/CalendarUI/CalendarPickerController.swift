import Foundation
import InputDataUI
import LoomCore
import TelegramContext
import LoomAppKit

public struct CalendarPickerOptions {
    public var height: CGFloat, modalHeight: CGFloat?, onlyFuture: Bool, limitedBy: Date?
    public var lowYear: Int, canBeNoYear: Bool, autoclose: Bool
    public init(height: CGFloat = 300, modalHeight: CGFloat? = nil, onlyFuture: Bool = false, limitedBy: Date? = nil, lowYear: Int = 2013, canBeNoYear: Bool = false, autoclose: Bool = true) {
        (self.height, self.modalHeight, self.onlyFuture) = (height, modalHeight, onlyFuture)
        (self.limitedBy, self.lowYear) = (limitedBy, lowYear)
        (self.canBeNoYear, self.autoclose) = (canBeNoYear, autoclose)
    }
}

public func calendarPickerController(context: any AccountContextProtocol, current: Date = Date(), options: CalendarPickerOptions = .init(), select: @escaping (Date) -> Void) -> LoomPresentable? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let height = Value.double(Double(options.modalHeight ?? options.height))
    weak var popover: LoomScreenController?
    let picker = LoomScreens.make(.bundled(id: "calendar.picker", bundle: .module), environment: environment, account: context, state: [
        "initialDate": .int(Int(current.timeIntervalSince1970)), "now": .int(Int(Date().timeIntervalSince1970)),
        "lowYear": .int(options.lowYear), "canBeNoYear": .bool(options.canBeNoYear), "onlyFuture": .bool(options.onlyFuture),
        "limitDate": options.limitedBy.map { .int(Int($0.timeIntervalSince1970)) } ?? .null,
        "height": height, "backingScale": .double(Double(context.window.backingScaleFactor)), "autoclose": .bool(options.autoclose)
    ], meta: ["presentation": options.modalHeight == nil ? "popover" : "modal", "height": height], onResult: { result in
        guard let seconds = result.asInt else { return }
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        if options.modalHeight == nil {
            popover?.closePopover()
            select(date)
        } else { DispatchQueue.main.async { select(date) } }
    })
    popover = picker as? LoomScreenController
    return picker
}
