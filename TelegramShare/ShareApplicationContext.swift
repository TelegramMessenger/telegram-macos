import Cocoa
import TGUIKit
import TelegramCore

import Postbox
import SwiftSignalKit



let telegramAccountAuxiliaryMethods = AccountAuxiliaryMethods(fetchResource: { account, resource, range, _ in
    return nil
}, fetchResourceMediaReferenceHash: { resource in
    return .single(nil)
}, prepareSecretThumbnailData: { _ in
    return nil
}, backgroundUpload: { _,_,_  in
    return .single(nil)
})



class AuthorizedApplicationContext {
    let context: AccountContext
    let rootController: SESelectController
    init(context: AccountContext, shareContext: NSExtensionContext) {
        self.context = context
        
        self.rootController = SESelectController(ShareObject(context, shareContext))
        context.account.network.shouldKeepConnection.set(.single(true))
    }
}

