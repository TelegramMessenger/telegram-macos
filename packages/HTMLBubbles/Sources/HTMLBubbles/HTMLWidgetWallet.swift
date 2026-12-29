import Postbox
import TelegramContext
import TelegramCore
import WidgetSandbox

public enum HTMLWidgetWallet {
    public static var openProfile: ((any AccountContextProtocol, TelegramUser, WalletCall, @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) -> Void)?
    public static var open: (any AccountContextProtocol, Message, WalletCall, @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) -> Void = { _, _, _, complete in complete(.failure(.notAllowed)) }
}
