import Cocoa
import LoomCore
import TGUIKit
import TelegramTheme

public struct ValuesSelectorValue <T> : Equatable where T : Equatable {
    public let localized: String
    public let value: T
    public init(localized: String, value: T) {
        self.localized = localized
        self.value = value
    }
}

public func ==<T>(lhs: ValuesSelectorValue<T>, rhs: ValuesSelectorValue<T>) -> Bool {
    return lhs.value == rhs.value
}

public func ValuesSelectorModalController<T>(values: [ValuesSelectorValue<T>], selected: ValuesSelectorValue<T>?, title: String, onComplete: @escaping (ValuesSelectorValue<T>) -> Void) -> ModalViewController? where T: Equatable {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
          let modal = LoomScreens.controller(
              "input.values",
              environment: environment,
              account: nil,
              state: ["values": ValuesSelectorLoomLibrary.records(values.map(\.localized))],
              onResult: { value in
                  guard let index = value.asInt, values.indices.contains(index) else { return }
                  onComplete(values[index])
              }
          ) as? LoomModalController else { return nil }
    modal.screen.titleText = title
    return modal
}

enum ValuesSelectorLoomLibrary {
    static func records(_ titles: [String]) -> Value {
        .list(titles.map { title in
            .record([
                "title": .string(title),
                "words": .list(title.split(separator: " ").map { .string($0.lowercased()) }),
            ])
        })
    }
}
