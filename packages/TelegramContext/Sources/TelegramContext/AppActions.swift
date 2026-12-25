import Foundation

public struct AppAction<Input, Output> {
    public let name: String

    public init(_ name: String) {
        self.name = name
    }
}

public enum AppActions {
    public static var missing: (String) -> Void = { _ in }
    private static var handlers: [String: Any] = [:]

    public static var names: [String] { handlers.keys.sorted() }

    public static func register<Input, Output>(_ action: AppAction<Input, Output>, _ handler: @escaping (any AccountContextProtocol, Input) -> Output) {
        assert(Thread.isMainThread)
        handlers[action.name] = handler
    }

    public static func unregister<Input, Output>(_ action: AppAction<Input, Output>) {
        handlers[action.name] = nil
    }

    public static func isRegistered<Input, Output>(_ action: AppAction<Input, Output>) -> Bool {
        handlers[action.name] is (any AccountContextProtocol, Input) -> Output
    }

    @discardableResult
    public static func perform<Input, Output>(_ action: AppAction<Input, Output>, _ context: any AccountContextProtocol, _ input: Input) -> Output? {
        guard let handler = handlers[action.name] as? (any AccountContextProtocol, Input) -> Output else {
            missing(action.name)
            return nil
        }
        return handler(context, input)
    }

    @discardableResult
    public static func perform<Output>(_ action: AppAction<Void, Output>, _ context: any AccountContextProtocol) -> Output? {
        perform(action, context, ())
    }
}
