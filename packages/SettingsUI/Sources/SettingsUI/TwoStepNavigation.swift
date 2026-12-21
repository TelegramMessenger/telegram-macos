import LoomCore
import InputDataUI
import TelegramContext
import LoomAppKit; import TelegramTheme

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

func registerTwoStepScreens() {
    let screens = ["settings.twostep", "settings.twostep.entry", "settings.twostep.reset"]
    for id in screens {
        LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context else { return nil }
            let reset = args.native("resetRoot", as: (() -> Void).self)
            let present = args.native("presentController", as: ((LoomScreenHost, Bool, Bool) -> Void).self)
                ?? settingsTwoStepPresenter(resetRoot: { _ in reset?() }) { context.bindings.rootNavigation() }
            let libraries = settingsConfirmations(context.window)
            let meta: [String: Value] = args.native("analytics", as: String.self).map { ["analytics": .string($0)] } ?? [:]
            return LoomScreenConfiguration(title: args.native("title"), libraries: libraries, meta: meta, configure: { controller in
                guard let screen = controller as? LoomScreenController else { return }
                if let credentials = args.native("credentials", as: AnyObject.self) {
                    _ = screen.hostObject("twoStep.credentials") { credentials }
                }
                screen.onPublish = { [weak screen] request in
                    guard let screen, case let .list(values) = request, (4...6).contains(values.count),
                          let target = values[0].asString, screens.contains(target), case let .record(state) = values[1] else { return }
                    var native: [String: Any] = ["presentController": present]
                    native["credentials"] = screen.hostObject("twoStep.credentials") as AnyObject?
                    if values.count > 4 { native["title"] = values[4].asString }
                    if values.count > 5 { native["analytics"] = values[5].asString }
                    if let next = LoomScreens.controller(target, context: context, state: state.dictionary, native: native) as? LoomScreenHost {
                        present(next, values[2].isTruthy, values[3].isTruthy)
                    }
                }
            })
        }
    }
}
