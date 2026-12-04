import LoomCore
import LoomTelegram

public struct AppConfiguration {
    let data: [String: Any]?
}

protocol AccountContextProtocol: AnyObject {
    var appConfiguration: AppConfiguration { get }
    func openAppeal(_ url: String)
}

private final class Context: AccountContextProtocol {
    let appConfiguration: AppConfiguration
    let effect: (String, [Value]) -> Void

    init(configuration: [String: Any], effect: @escaping (String, [Value]) -> Void) {
        self.appConfiguration = AppConfiguration(data: configuration)
        self.effect = effect
    }

    func openAppeal(_ url: String) {
        effect("openAppeal", [.string(url)])
    }
}

enum AppActions {
    enum Action { case passkeysOpenAppealLink }

    static func perform(_ action: Action, _ context: any AccountContextProtocol, _ url: String) {
        context.openAppeal(url)
    }
}

public func frozenAccountFixture(
    _ configuration: [String: Any],
    effect: @escaping (String, [Value]) -> Void
) -> LoomLibraries {
    let context = Context(configuration: configuration, effect: effect)
    let library = FrozenAccountLoomLibrary.make(context: context)
    let ui = LoomLibraries([LoomTelegramLibraries.ui])
    ui.implementAction("ui.done") { _, _ in
        withExtendedLifetime(context) {}
    }
    return library.merged(with: ui)
}
