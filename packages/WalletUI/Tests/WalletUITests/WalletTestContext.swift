import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
import UITestSupport

final class WalletTestContext: TestAccountContext, LoomUIContextProviding {
    private let testWindow = WalletTestSurface.window()
    private let walletEngine: TelegramEngine
    override var account: Account { walletEngine.account }
    override var engine: TelegramEngine { walletEngine }

    private(set) lazy var loomUI: LoomUIEnvironment = {
        let libraries = LoomTelegramLibraries.registry(), window = testWindow
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in window }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        return LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }
    }()
    init(_ account: Account) {
        walletEngine = TelegramEngine(account: account)
        super.init(window: testWindow)
    }
}
