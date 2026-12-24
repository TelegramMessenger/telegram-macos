import LoomCore
import LoomTelegram

extension LoomBind {
    var app: AppLibrary { AppLibrary(libraries: libraries) }

    struct AppLibrary {
        let libraries: LoomLibraries

        func paymentInfo(_ body: @escaping (_ field: String, _ call: LoomCall) -> Void) { libraries.bindAction("app.paymentInfo", body) }
        func paymentShipping(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.paymentShipping", body) }
        func paymentMethod(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.paymentMethod", body) }
        func paymentPassword(_ body: @escaping (_ title: String, _ description: String, _ call: LoomCall) -> Void) { libraries.bindAction("app.paymentPassword", body) }
        func paymentVerification(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("app.paymentVerification", body) }
    }
}
