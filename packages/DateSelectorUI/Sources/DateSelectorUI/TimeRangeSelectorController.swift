import TGUIKit
import TelegramContext
import InputDataUI
import LoomCore

public func TimeRangeSelectorController(context: any AccountContextProtocol, from: TimePickerOption, to: TimePickerOption, title: String, ok: String, fromString: String, toString: String, updatedValue: @escaping (TimePickerOption, TimePickerOption) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "app.time_range_picker", bundle: .module),
        environment: environment,
        account: context,
        title: title,
        buttonTitle: ok,
        state: ["from": from.loomValue, "to": to.loomValue, "fromLabel": .string(fromString), "toLabel": .string(toString)],
        onResult: { value in
            guard case let .record(range) = value,
                  let from = TimePickerOption(loomValue: range["from"]),
                  let to = TimePickerOption(loomValue: range["to"]) else { return }
            updatedValue(from, to)
        }
    ) as? ModalViewController
}

private extension TimePickerOption {
    var loomValue: Value {
        .record(["hours": .int(Int(hours)), "minutes": .int(Int(minutes)), "seconds": seconds.map { .int(Int($0)) } ?? .null])
    }

    init?(loomValue: Value?) {
        guard case let .record(time)? = loomValue,
              let hours = time["hours"]?.asInt.flatMap(Int32.init(exactly:)),
              let minutes = time["minutes"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
        self.init(hours: hours, minutes: minutes, seconds: time["seconds"]?.asInt.flatMap(Int32.init(exactly:)))
    }
}
