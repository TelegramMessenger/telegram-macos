import Cocoa
import ChatPermissions
import TGUIKit
import TelegramCore

import Postbox
import Localization
import TelegramUtils
import AlertsUI
public class FWDNavigationAction: NavigationModalAction {
    
    public let messages:[Message]
    
    public var ids:[MessageId] {
        return messages.map{$0.id}
    }
    public init(messages:[Message], displayName:String) {
        self.messages = messages
        
        super.init(reason: L.forwardModalAction.title(messages.count), desc: L.forwardModalAction.description(messages.count, displayName))
    }
    
    public override func isInvokable(for value:Any) -> Bool {
        if let value = value as? Peer {
            return value.canSendMessage(false)
        }
        return true
    }
    
    public override func alertError(for value:Any, with window:Window) -> Void {
        if let _ = value as? Peer {
            alert(for: window, info: L.alert.forwardError)
        }
    }
    
}
