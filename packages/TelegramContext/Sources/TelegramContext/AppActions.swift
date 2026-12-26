import ColorPalette
import Foundation
import SwiftSignalKit
import TelegramCore

public enum NotificationAuthorizationStatus: Int {
    case notDetermined = 0
    case denied = 1
    case authorized = 2
    case provisional = 3
}

public struct AppAction<Input, Output> {
    public let name: String

    public init(_ name: String) {
        self.name = name
    }
}

public extension AppAction where Input == Void, Output == Signal<NotificationAuthorizationStatus, NoError> {
    static var notificationAuthorizationStatus: Self { .init("notifications.authorizationStatus") }
}

public extension AppAction where Input == (TelegramTheme, ColorPalette?, Bool), Output == Signal<Never, Void> {
    static var settingsDownloadAndApplyCloudTheme: Self { .init("settings.downloadAndApplyCloudTheme") }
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
