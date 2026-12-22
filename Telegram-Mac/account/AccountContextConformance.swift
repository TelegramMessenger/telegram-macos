import PlatformServices
#if SHARE
import TelegramContextShare
#else
import TelegramContext
#endif

extension AccountContext: AccountContextProtocol { var hostWindow: PlatformWindow { window } }
