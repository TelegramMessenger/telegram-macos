import InputDataUI
import Foundation
import TelegramContext

func fileSizeLimitExceed(context: any AccountContextProtocol, fileSize: Int64) -> Bool {
    fileSize <= context.limit(.uploadBytes)
}

func showFileLimit(context: any AccountContextProtocol, fileSize: Int64?) {
    let show = {
        if context.isPremium {
            LoomAppUI.info(L.app.maxFileSizeNew(String.prettySized(with: context.limit(.uploadBytes), afterDot: 0, round: true)), for: context.hostWindow)
        } else {
            showPremiumLimit(context: context, type: .uploadFile(fileSize.map(Int.init)))
        }
    }
    guard let top = LoomModals.controllers(in: context.hostWindow).last else { return show() }
    _ = top.modalWhenReady(show)
}
