import LoomCore
import InputDataUI
import TelegramContext
import LoomUI; import TelegramTheme

func settingsTwoStepPresenter(
    resetRoot: @escaping (LoomNavigationHost) -> Void = removeUntilPrivacyAndSecurity,
    _ navigation: @escaping () -> LoomNavigationHost?
) -> (LoomScreenHost, Bool, Bool) -> Void {
    { controller, isRoot, animated in
        guard let navigation = navigation() else { return }
        if isRoot { resetRoot(navigation) }
        if animated { LoomScreens.open(controller, in: navigation) }
        else { navigation.stackInsert(controller, at: navigation.stack.count) }
    }
}

func openSettingsTwoStep(_ configuration: TwoStepVeriticationAccessConfiguration?, context: any AccountContextProtocol, navigation: @escaping () -> LoomNavigationHost?) {
    var native: [String: Any] = ["presentController": settingsTwoStepPresenter(navigation)]
    switch configuration {
    case nil, .notSet(nil): break
    case .notSet: native["analytics"] = "settings.privacy.two_step.setup"
    case .set: native["analytics"] = "settings.privacy.two_step.password"
    }
    guard let navigation = navigation() else { return }
    LoomScreens.open("settings.twostep", context: context, state: configuration.map { ["config": $0.record] } ?? [:], native: native, presentation: .push, navigation: navigation)
}

final class TwoStepScreens: LoomBoundLibrary {
    private let context: any AccountContextProtocol, present: (LoomScreenHost, Bool, Bool) -> Void, flow: LoomPasswordFlow, analytics: String?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let reset: (() -> Void)? = arguments.native("resetRoot")
        (self.context, analytics) = (context, arguments.native("analytics"))
        flow = LoomPasswordFlow(context.engine.auth, arguments.native("credentials") ?? LoomPasswordFlow.Credentials())
        present = arguments.native("presentController") ?? settingsTwoStepPresenter(resetRoot: { _ in reset?() }) { context.bindings.rootNavigation() }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        if let analytics { screen.meta["analytics"] = .string(analytics) }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("twoStep") { flow }
        screen.onPublish = { [context, present, credentials = flow.credentials] request in
            guard case let .list(values) = request, (4...6).contains(values.count),
                  let target = values[0].asString, target.hasPrefix("settings.twostep"), case let .record(state) = values[1] else { return }
            var native: [String: Any] = ["presentController": present, "credentials": credentials]
            if values.count > 4 { native["title"] = values[4].asString }
            if values.count > 5 { native["analytics"] = values[5].asString }
            if let next = LoomScreens.controller(target, context: context, state: state.dictionary, native: native) as? LoomScreenHost {
                present(next, values[2].isTruthy, values[3].isTruthy)
            }
        }
    }
}
