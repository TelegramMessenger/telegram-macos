import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit

public enum InputDataLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("input.urlformatter", bundle: .module)
        LoomScreenRegistry.register("input.text", bundle: .module)
        LoomScreenRegistry.register("input.values", bundle: .module)
        LoomScreenRegistry.register("input.number", bundle: .module)
        LoomScreenRegistry.register("input.options", bundle: .module)
        LoomScreenRegistry.register("alerts.loom_app_error", bundle: .module)
        LoomScreenRegistry.registerScreen("input.password", bundle: .module) { _, args in
            let check = args.native("check", as: ((String) -> Signal<Never, String>).self)
            return LoomScreenConfiguration(
                meta: args.native("push", as: Bool.self) == true ? ["presentation": .string("push")] : [:],
                configure: { presentable in
                    guard let screen = (presentable as? LoomScreenModal)?.screen ?? presentable as? LoomScreenController else { return }
                    if let check {
                        screen.secretChecker = { password, call in
                            call.complete(check(password), error: {
                                $0 == "wrong" ? ["kind": "wrong"].loomValue : $0.isEmpty ? ["kind": "generic"].loomValue : ["kind": "custom", "message": $0].loomValue
                            })
                        }
                    }
                    screen.afterDisappear = { [weak screen] in
                        screen?.loomView?.secretField("input.password").clear()
                        screen?.handle("removed")
                        screen?.loomView?.runtime.stopSources()
                    }
                }
            )
        }
    }
}
