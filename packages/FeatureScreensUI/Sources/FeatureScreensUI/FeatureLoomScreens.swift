import Foundation
import InputDataUI
import LoomCore
import TelegramContext

final class CalendarClock: LoomBoundLibrary {
    private let backingScale: CGFloat
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        backingScale = context.window.backingScaleFactor
    }
    func bind(_ screen: inout LoomScreenConfiguration) {
        let now = Value.int(Int(Date().timeIntervalSince1970))
        screen.state.merge(["initialDate": now, "now": now, "backingScale": .double(Double(backingScale))]) { opened, _ in opened }
    }
}
