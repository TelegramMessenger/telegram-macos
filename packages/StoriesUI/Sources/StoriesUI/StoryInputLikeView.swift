import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import FoundationUtils
import ChatUI
import SceneEffects
import TelegramContext
import InlineStickers
import Reactions
import TelegramMediaUtils
import TelegramUtils
import InlineStickerLayer
import LoomCore
import LoomUI

final class StoryInputLikeView: Control, LoomNativeControl {
    private var myReaction: MessageReaction.Reaction?
    private var story: StoryContentItem?
    private var state: StoryInteraction.State?
    private var reaction: InlineStickerItemLayer?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
        userInteractionEnabled = false
        isAccessibilityDecorative = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var view: NSView {
        self
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    var hasReaction: Bool {
        reaction != nil
    }

    override func layout() {
        super.layout()
        if let reaction {
            reaction.frame = focus(reaction.frame.size)
        }
    }

    func react(_ reaction: StoryReactionAction, state: StoryInteraction.State, context: any AccountContextProtocol) {
        self.myReaction = reaction.item.reaction
        if let view = self.reaction {
            performSublayerRemoval(view, animated: true, scale: true)
        }
        let layer: InlineStickerItemLayer? = makeView(reaction.item.reaction, state: state, context: context, appear: true)
        if let layer = layer {
            layer.animateAlpha(from: 0, to: 1, duration: 0.2)
            layer.animateScale(from: 0.1, to: 1, duration: 0.2)

            layer.isPlayable = true
        }
        self.reaction = layer
        
        
        playReaction(reaction, context: context)
    }
    
    
    func playReaction(_ reaction: StoryReactionAction, context: any AccountContextProtocol) -> Void {
         
                  
         var file: TelegramMediaFile?
         var effectFileId: Int64?
         var effectFile: TelegramMediaFile?
         switch reaction.item {
         case let .custom(fileId, f):
             file = f
             effectFileId = fileId
         case let .builtin(string):
             let reaction = context.reactions.available?.reactions.first(where: { $0.value.string.withoutColorizer == string.withoutColorizer })
             file = reaction?.selectAnimation._parse()
             effectFile = reaction?.aroundAnimation?._parse()
         case .stars:
             break
         }
         
         guard let icon = file else {
             return
         }
                
                 
         let finish:()->Void = {
             
         }
                  
         let play:(NSView, TelegramMediaFile)->Void = { container, icon in
             
             if let effectFileId = effectFileId {
                 let player = CustomReactionEffectView(frame: NSMakeSize(80, 80).bounds, context: context, fileId: effectFileId)
                 player.isEventLess = true
                 player.triggerOnFinish = { [weak player] in
                     player?.removeFromSuperview()
                     finish()
                 }
                 let rect = CGRect(origin: CGPoint(x: (container.frame.width - player.frame.width) / 2, y: (container.frame.height - player.frame.height) / 2), size: player.frame.size)
                 player.frame = rect
                 container.addSubview(player)
                 
             } else if let effectFile = effectFile {
                 let player = InlineStickerItemLayer(account: context.account, file: effectFile, size: NSMakeSize(80, 80), playPolicy: .playCount(1))
                 player.isPlayable = true
                 player.superview = container
                 player.frame = NSMakeRect((container.frame.width - player.frame.width) / 2, (container.frame.height - player.frame.height) / 2, player.frame.width, player.frame.height)
                 
                 container.layer?.addSublayer(player)
                 player.triggerOnState = (.finished, { [weak player] state in
                     player?.removeFromSuperlayer()
                     finish()
                 })
             }
         }
         
         let layer = InlineStickerItemLayer(account: context.account, file: icon, size: NSMakeSize(25, 25))

         let completed: (Bool)->Void = { [weak self]  _ in
             DispatchQueue.main.async {
                 if let container = self {
                     play(container, icon)
                 }
             }
         }
         if let fromRect = reaction.fromRect {
             let toRect = self.convert(self.frame.size.bounds, to: nil)
             
             let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
             let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)
             parabollicReactionAnimation(layer, fromPoint: from, toPoint: to, window: context.window, completion: completed)
         } else {
             play(self, icon)
         }
     }
     
    
    
    private func makeView(_ reaction: MessageReaction.Reaction, state: StoryInteraction.State, context: any AccountContextProtocol, appear: Bool = false) -> InlineStickerItemLayer? {
        let layer: InlineStickerItemLayer?
        var size = NSMakeSize(25, 25)
        switch reaction {
        case let .custom(fileId):
            layer = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .onceEnd)
        case .builtin:
            if reaction == .defaultStoryLike {
                size = NSMakeSize(30, 30)
                let file = TelegramMediaFile(fileId: .init(namespace: 0, id: 0), partialReference: nil, resource: LocalBundleResource(name: "Icon_StoryLike_Holder", ext: "", color: darkAppearance.colors.redUI), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
                layer = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .onceEnd, textColor: NSColor(0xffffff))
            } else {
                if let animation = state.reactions?.reactions.first(where: { $0.value == reaction }) {
                    let file = appear ? animation.activateAnimation._parse() : animation.selectAnimation._parse()
                    layer = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .onceEnd)
                } else {
                    layer = nil
                }
            }
        case .stars:
            layer = nil
        }
        if let layer = layer {
            layer.frame = focus(size)
            self.layer?.addSublayer(layer)
            layer.isPlayable = false
        }
        return layer
    }
    
    func update(_ story: StoryContentItem, state: StoryInteraction.State, context: any AccountContextProtocol, animated: Bool) {
        self.story = story
        self.state = state
        guard let state = self.state else {
            return
        }
        
        if let reaction = story.storyItem.myReaction, !state.wideInput {
            if self.myReaction != reaction {
                if let view = self.reaction {
                    performSublayerRemoval(view, animated: animated, scale: true)
                }
                let layer: InlineStickerItemLayer? = makeView(reaction, state: state, context: context)
                
                if let layer = layer {
                    if animated {
                        layer.animateAlpha(from: 0, to: 1, duration: 0.2)
                        layer.animateScale(from: 0.1, to: 1, duration: 0.35, timingFunction: .spring)
                    }
                }
                self.reaction = layer
            }
            self.myReaction = story.storyItem.myReaction
        } else if let view = reaction {
            performSublayerRemoval(view, animated: animated)
            self.reaction = nil
            self.myReaction = nil
        }
    }
}
