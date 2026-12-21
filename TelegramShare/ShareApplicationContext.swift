import Foundation
import TelegramCore
import SwiftSignalKit

let telegramAccountAuxiliaryMethods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in
    return nil
}, fetchResourceMediaReferenceHash: { _ in
    return .single(nil)
}, prepareSecretThumbnailData: { _ in
    return nil
}, backgroundUpload: { _, _, _ in
    return .single(nil)
})

class AuthorizedApplicationContext {
    let rootController: SESelectController
    init(context: AccountContext, shareContext: NSExtensionContext) {
        self.rootController = SESelectController(ShareObject(context, shareContext))
        context.account.network.shouldKeepConnection.set(.single(true))
    }
}

