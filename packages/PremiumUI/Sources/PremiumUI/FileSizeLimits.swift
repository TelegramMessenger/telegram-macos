import InputDataUI
import Foundation
import TelegramContext
import TelegramUtils

func fileSizeLimitExceed(context: any AccountContextProtocol, fileSize: Int64) -> Bool {
    fileSize <= (context.isPremium ? context.premiumLimits.upload_max_fileparts_premium : context.premiumLimits.upload_max_fileparts_default)
}

func showFileLimit(context: any AccountContextProtocol, fileSize: Int64?) {
    if context.isPremium {
        LoomAppUI.info(L.app.maxFileSizeNew(String.prettySized(with: context.premiumLimits.upload_max_fileparts_premium, afterDot: 0, round: true)), for: context.hostWindow)
    } else {
        showPremiumLimit(context: context, type: .uploadFile(fileSize.map(Int.init)))
    }
}
