import Cocoa
import ChatPermissions
import TGUIKit
import Postbox
import TelegramCore

import SwiftSignalKit
import Localization
import TelegramUtils
import AlertsUI

public class ShareInlineResultNavigationAction: NavigationModalAction {

    public let payload:String
    public init(payload:String, botName:String) {
        self.payload = payload
        super.init(reason: L.inlineModalAction.title, desc: L.inlineModalAction.desc(botName))
    }
    
    public override func isInvokable(for value:Any) -> Bool {
        if let value = value as? Peer, value.canSendMessage(false) {
            return true
        }
        return false
    }
    
    public override func alertError(for value:Any, with window:Window) -> Void {
        if let _ = value as? Peer {
            alert(for: window, info: L.alert.forwardError)
        }
    }
}
