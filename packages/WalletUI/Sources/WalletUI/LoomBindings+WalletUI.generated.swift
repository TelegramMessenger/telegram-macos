import LoomCore
import LoomTelegram

extension LoomBind {
    var app: AppLibrary { AppLibrary(libraries: libraries) }

    struct AppLibrary {
        let libraries: LoomLibraries

        func collectibleTiles(_ body: @escaping (_ emit: LoomEmit) -> () -> Void) { libraries.bindSource("app.collectibleTiles", body) }
        func transferPlace<R: LoomValueConvertible>(_ body: @escaping (_ id: String) -> R) { libraries.bindPure("app.transferPlace", body) }
        func openWallet(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.openWallet", body) }
        func walletSend(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.walletSend", body) }
        func walletReceive(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.walletReceive", body) }
        func walletTransfer(_ body: @escaping (_ summary: Value, _ call: LoomCall) -> Void) { libraries.bindAction("app.walletTransfer", body) }
        func walletTransferDetails(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.walletTransferDetails", body) }
        func diamondTap(_ body: @escaping (_ x: Double, _ call: LoomCall) -> Void) { libraries.bindAction("app.diamondTap", body) }
        func diamondDrag(_ body: @escaping (_ dx: Double, _ dy: Double, _ vx: Double, _ vy: Double, _ began: Bool, _ ended: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("app.diamondDrag", body) }
    }

    var walletCollectibleGrid: WalletCollectibleGridLibrary { WalletCollectibleGridLibrary(libraries: libraries) }

    struct WalletCollectibleGridLibrary {
        let libraries: LoomLibraries

        func lift(_ body: @escaping (_ address: String, _ x: Double, _ y: Double, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.lift", body) }
        func move(_ body: @escaping (_ address: String, _ x: Double, _ y: Double, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.move", body) }
        func release(_ body: @escaping (_ address: String, _ x: Double, _ y: Double, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.release", body) }
        func magnify(_ body: @escaping (_ magnification: Double, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.magnify", body) }
        func rotate(_ body: @escaping (_ degrees: Double, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.rotate", body) }
        func appeared(_ body: @escaping (_ address: String, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.appeared", body) }
        func disappeared(_ body: @escaping (_ address: String, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.disappeared", body) }
        func open(_ body: @escaping (_ address: String, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.open", body) }
        func menu(_ body: @escaping (_ address: String, _ facts: LoomRecord, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.menu", body) }
        func perform(_ body: @escaping (_ address: String, _ action: String, _ call: LoomCall) -> Void) { libraries.bindAction("walletCollectibleGrid.perform", body) }
    }
}
