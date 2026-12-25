import PlatformServices
#if SHARE
import TelegramContextShare
#else
import TelegramContext
#endif

extension AccountContext: AccountContextProtocol {}
#if SHARE
typealias AccountContextBase = AccountContextCore<SharedAccountContext>
typealias SharedAccountContextBase = SharedAccountCore
#else
typealias AccountContextBase = AppContext<SharedAccountContext>
typealias SharedAccountContextBase = AppShared
extension AccountContext: AppAccountContext {}
#endif
