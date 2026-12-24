import Foundation

extension ChatController {
    func installScreenEffectsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.runPremiumScreenEffect = { [weak self] message, mirror, isIncoming in
            guard let self, self.page?.isOnScreen == true, let content = context.window.contentHost else { return }
            self.emojiEffects.addPremiumEffect(mirror: mirror, isIncoming: isIncoming, messageId: message.id, viewFrame: context.window.frame.size.bounds, for: content)
        }

        chatInteraction.runEmojiScreenEffect = { [weak self] emoji, message, mirror, isIncoming in
            guard let self, self.page?.isOnScreen == true, let content = context.window.contentHost else { return }
            self.emojiEffects.addAnimation(emoji.fixed, mirror: mirror, isIncoming: isIncoming, messageId: message.id, animationSize: NSMakeSize(350, 350), viewFrame: context.window.frame.size.bounds, for: content)
        }

        chatInteraction.runReactionEffect = { [weak self] value, messageId, isLarge in
            guard let self, self.page?.isOnScreen == true, let content = context.window.contentHost else { return }
            self.emojiEffects.addReactionAnimation(value, index: nil, messageId: messageId, animationSize: NSMakeSize(80, 80), isLarge: isLarge, viewFrame: context.window.frame.size.bounds, for: content)
        }
    }
}
