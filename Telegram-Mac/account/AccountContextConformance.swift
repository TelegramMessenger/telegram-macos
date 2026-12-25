import PlatformServices
#if SHARE
import TelegramContextShare
#else
import AppWiring
import TelegramContext
#endif

extension AccountContext: AccountContextProtocol {}
#if SHARE
typealias AccountContextBase = AccountContextCore<SharedAccountContext>
#else
typealias AccountContextBase = AppContext<SharedAccountContext>
extension AccountContext: AppAccountContext {}
#endif
