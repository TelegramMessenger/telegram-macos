import Cocoa
import TGUIKit
final class NativeSeparator: SeparatorEnvironment {
func bind(_ info: FixtureTopicInfo, threadId: Int64, context: FixtureContext, animated: Bool = false) {

                
                if let avatarView {
                    performSubviewRemoval(avatarView, animated: animated)
                    self.avatarView = nil
                }
                
                let fileId = info.icon ?? 0
                if let view = self.iconView, view.animateLayer.fileId == fileId || view.animateLayer.fileId == threadId {
                } else {
                    if let iconView {
                        iconView.removeFromSuperview()
                        self.iconView = nil
                    }
                    
                    let file: TelegramMediaFile?
                    if fileId == 0 {
                        file = ChatInterfaceHooks.shared.makeTopicIconFile(info.title, info.iconColor, threadId == 1)
                    } else {
                        file = nil
                    }
                    
                    let animatedView = InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId == 0 ? threadId : fileId, file: file, emoji: ""), size: NSMakeSize(18, 18))
                    
                    self.iconView = animatedView
                    containerView.addSubview(animatedView)
                }

}
}
final class CandidateSeparator: SeparatorEnvironment {
func bind(_ info: FixtureTopicInfo, threadId: Int64, context: FixtureContext, animated: Bool = false) {

                
                if let avatarView {
                    performSubviewRemoval(avatarView, animated: animated)
                    self.avatarView = nil
                }
                
                let fileId = info.icon ?? 0
                let identity = ChatTopicIconIdentity(account: context.account, fileId: fileId, title: info.title, iconColor: info.iconColor, isGeneral: threadId == 1, generalColor: theme.chatList.badgeMutedBackgroundColor, customColor: theme.colors.accent)
                if self.iconView == nil || topicIconIdentity != identity {
                    topicIconIdentity = identity
                    if let iconView {
                        iconView.removeFromSuperview()
                        self.iconView = nil
                    }
                    
                    let file: TelegramMediaFile?
                    if fileId == 0 {
                        file = ChatInterfaceHooks.shared.makeTopicIconFile(info.title, info.iconColor, threadId == 1)
                    } else {
                        file = nil
                    }
                    
                    let animatedView = InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId == 0 ? threadId : fileId, file: file, emoji: ""), size: NSMakeSize(18, 18))
                    
                    self.iconView = animatedView
                    containerView.addSubview(animatedView)
                }

}
}
final class NativeVertical: VerticalEnvironment {
func bind(_ item: FixtureVerticalItem, fileId: Int64, animated: Bool = false) {

                if let photoView {
                    performSubviewRemoval(photoView, animated: animated)
                    self.photoView = nil
                }
                if let imageView {
                    performSubviewRemoval(imageView, animated: animated)
                    self.imageView = nil
                }
                
                if let view = self.animatedView, view.animateLayer.fileId == fileId || view.animateLayer.fileId == item.item.uniqueId {
                } else {
                    if let animatedView {
                        performSubviewRemoval(animatedView, animated: animated)
                        self.animatedView = nil
                    }
                    
                    let file: TelegramMediaFile?
                    if fileId == 0, let data = item.item.item?.threadData?.info {
                        file = ChatInterfaceHooks.shared.makeTopicIconFile(data.title, data.iconColor, item.item.uniqueId == 1)
                    } else {
                        file = nil
                    }
                    
                    let animatedView = InlineStickerView(account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, emoji: .init(fileId: fileId == 0 ? item.item.uniqueId : fileId, file: file, emoji: ""), size: NSMakeSize(30, 30), playPolicy: .framesCount(1))
                    self.animatedView = animatedView
                    self.addSubview(animatedView, positioned: .below, relativeTo: self)
                }

}
}
final class CandidateVertical: VerticalEnvironment {
func bind(_ item: FixtureVerticalItem, fileId: Int64, animated: Bool = false) {

                if let photoView {
                    performSubviewRemoval(photoView, animated: animated)
                    self.photoView = nil
                }
                if let imageView {
                    performSubviewRemoval(imageView, animated: animated)
                    self.imageView = nil
                }
                
                let info = item.item.item?.threadData?.info
                let identity = ChatTopicIconIdentity(account: item.context.account, fileId: fileId, title: info?.title, iconColor: info?.iconColor ?? 0, isGeneral: item.item.uniqueId == 1, generalColor: theme.chatList.badgeMutedBackgroundColor, customColor: theme.colors.accent, fallbackId: item.item.uniqueId)
                if self.animatedView == nil || topicIconIdentity != identity {
                    topicIconIdentity = identity
                    if let animatedView {
                        performSubviewRemoval(animatedView, animated: animated)
                        self.animatedView = nil
                    }
                    
                    let file: TelegramMediaFile?
                    if fileId == 0, let data = item.item.item?.threadData?.info {
                        file = ChatInterfaceHooks.shared.makeTopicIconFile(data.title, data.iconColor, item.item.uniqueId == 1)
                    } else {
                        file = nil
                    }
                    
                    let animatedView = InlineStickerView(account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, emoji: .init(fileId: fileId == 0 ? item.item.uniqueId : fileId, file: file, emoji: ""), size: NSMakeSize(30, 30), playPolicy: .framesCount(1))
                    self.animatedView = animatedView
                    self.addSubview(animatedView, positioned: .below, relativeTo: self)
                }

}
}
