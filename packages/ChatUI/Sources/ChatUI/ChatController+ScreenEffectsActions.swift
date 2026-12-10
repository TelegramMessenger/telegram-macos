import Cocoa

extension ChatController {
    func installScreenEffectsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.runPremiumScreenEffect = { [weak self] message, mirror, isIncoming in
            guard let strongSelf = self else {
                return
            }
            let messageId = message.id
            if strongSelf.isOnScreen {
                strongSelf.emojiEffects.addPremiumEffect(mirror: mirror, isIncoming: isIncoming, messageId: messageId, viewFrame: context.window.bounds, for: context.window.contentView!)
            }
        }

        chatInteraction.runEmojiScreenEffect = { [weak self] emoji, message, mirror, isIncoming in
            guard let strongSelf = self else {
                return
            }
            let messageId = message.id
            if strongSelf.isOnScreen {
                strongSelf.emojiEffects.addAnimation(emoji.fixed, index: nil, mirror: mirror, isIncoming: isIncoming, messageId: messageId, animationSize: NSMakeSize(350, 350), viewFrame: context.window.bounds, for: context.window.contentView!)
            }
        }

        chatInteraction.runReactionEffect = { [weak self] value, messageId, isLarge in
            guard let strongSelf = self else {
                return
            }
            if strongSelf.isOnScreen {
                strongSelf.emojiEffects.addReactionAnimation(value, index: nil, messageId: messageId, animationSize: NSMakeSize(80, 80), isLarge: isLarge, viewFrame: context.window.bounds, for: context.window.contentView!)
            }
        }
    }
}
