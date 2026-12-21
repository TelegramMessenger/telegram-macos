import StarsUI

func installPaymentsUIHooks() {
    installPaymentsHooks(.init(meUrlHost: {
        return appDelegate?.currentContext?.meUrlHost
    }))
}
