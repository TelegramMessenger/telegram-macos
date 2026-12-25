import ChatUI

extension ChatInteraction {
    var context: AccountContext {
        return self.interactionContext as! AccountContext
    }
}
