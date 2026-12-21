import LoomCore
import LoomTelegram

extension LoomBind {
    var app: AppLibrary { AppLibrary(libraries: libraries) }

    struct AppLibrary {
        let libraries: LoomLibraries

        func openWallet(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.openWallet", body) }
        func walletSend(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.walletSend", body) }
        func walletReceive(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.walletReceive", body) }
        func walletTransfer(_ body: @escaping (_ summary: Value, _ call: LoomCall) -> Void) { libraries.bindAction("app.walletTransfer", body) }
        func walletTransferDetails(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.walletTransferDetails", body) }
        func diamondTap(_ body: @escaping (_ x: Double, _ call: LoomCall) -> Void) { libraries.bindAction("app.diamondTap", body) }
        func diamondDrag(_ body: @escaping (_ dx: Double, _ dy: Double, _ vx: Double, _ vy: Double, _ began: Bool, _ ended: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("app.diamondDrag", body) }
    }
}
