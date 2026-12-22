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
    var state: [String: Value] = [:]
    var native: [String: Any] = ["presentController": settingsTwoStepPresenter(navigation)]
    switch configuration {
    case let .notSet(pending):
        state["config"] = ["set": false, "pendingEmail": pending.map { ["pattern": .string($0.pattern), "codeLength": $0.codeLength.map { .int(Int($0)) } ?? .null] } ?? .null]
        if pending != nil { native["analytics"] = "settings.privacy.two_step.setup" }
    case let .set(hint, recovery, secure, reset):
        state["config"] = ["set": true, "hint": .string(hint), "hasRecoveryEmail": .bool(recovery), "hasSecureValues": .bool(secure), "resetAt": reset.map { .int(Int($0)) } ?? .null]
        native["analytics"] = "settings.privacy.two_step.password"
    case nil: break
    }
    guard let navigation = navigation() else { return }
    LoomScreens.open("settings.twostep", context: context, state: state, native: native, presentation: .push, navigation: navigation)
}

final class TwoStepScreens: LoomBoundLibrary {
    private let context: any AccountContextProtocol, present: (LoomScreenHost, Bool, Bool) -> Void, credentials: AnyObject?, analytics: String?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let reset: (() -> Void)? = arguments.native("resetRoot")
        (self.context, credentials, analytics) = (context, arguments.native("credentials"), arguments.native("analytics"))
        present = arguments.native("presentController") ?? settingsTwoStepPresenter(resetRoot: { _ in reset?() }) { context.bindings.rootNavigation() }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        if let analytics { screen.meta["analytics"] = .string(analytics) }
    }

    func attach(_ screen: LoomScreenController) {
        if let credentials { _ = screen.hostObject("twoStep.credentials") { credentials } }
        screen.onPublish = { [weak screen, context, present] request in
            guard let screen, case let .list(values) = request, (4...6).contains(values.count),
                  let target = values[0].asString, target.hasPrefix("settings.twostep"), case let .record(state) = values[1] else { return }
            var native: [String: Any] = ["presentController": present]
            native["credentials"] = screen.hostObject("twoStep.credentials") as AnyObject?
            if values.count > 4 { native["title"] = values[4].asString }
            if values.count > 5 { native["analytics"] = values[5].asString }
            if let next = LoomScreens.controller(target, context: context, state: state.dictionary, native: native) as? LoomScreenHost {
                present(next, values[2].isTruthy, values[3].isTruthy)
            }
        }
    }
}
