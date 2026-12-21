import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import LoomAppKit

public final class PaidReactionTarget {
    private let message: EngineMessage?
    private let stream: EnginePeer?
    private let leaders: [GroupCallMessagesContext.TopStarsItem]
    private let react: ((Int) -> Void)?
    private weak var context: (any AccountContextProtocol)?
    private var sent = false
    public private(set) var peer: Peer?
    let maximum: Int

    init(context: any AccountContextProtocol, message: EngineMessage?, live: (EnginePeer, [GroupCallMessagesContext.TopStarsItem], (Int) -> Void)?) {
        self.context = context
        maximum = max(1, Int(context.appConfiguration.getGeneralValue("stars_paid_reaction_amount_max", orElse: 1)))
        self.message = message
        stream = live?.0
        leaders = live?.1 ?? []
        react = live?.2
        peer = live?.0._asPeer() ?? message.flatMap { $0.peers[$0.id.peerId] }
    }

    private func send(_ amount: Int, privacy: TelegramPaidReactionPrivacy, origin: String, call: LoomCall) {
        guard !sent, let context, (1...maximum).contains(amount) else { return }
        sent = true
        guard let message else {
            react?(amount)
            return
        }
        let view = call.origin as? LoomView
        let rect = view.flatMap { view in view.element(id: origin).map { view.convert(view.rect(of: $0), to: nil) } }
        context.reactions.sendStarsReaction(message.id, count: amount, privacy: privacy, fromRect: rect)
    }

    public var binding: (message: EngineMessage?, stream: EnginePeer?, snapshot: [GroupCallMessagesContext.TopStarsItem], update: (Peer?) -> Void, send: (Int, TelegramPaidReactionPrivacy, String, LoomCall) -> Void) {
        (message, stream, leaders, { [weak self] in self?.peer = $0 }, send)
    }
}

extension StarsLoomScreens {
    static func reaction(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        let message = args.native("message", as: Message.self).map { EngineMessage($0) }
        let live: (EnginePeer, [GroupCallMessagesContext.TopStarsItem], (Int) -> Void)? = args.native("live")
        guard let context = args.context, (message == nil) != (live == nil), let provider = context as? LoomUIContextProviding,
              let appearance = InputDataUIHooks.shared.loomEnvironment(args.native("presentation") ?? theme) else { return nil }
        let target = PaidReactionTarget(context: context, message: message, live: live)
        let images = LoomPeerAvatars.make(account: context.account, fallback: provider.loomImages, placeholderFont: { .avatar($0.width == 50 ? 18 : 13) })
        return LoomScreenConfiguration(environment: appearance, state: ["live": .bool(live != nil), "maximum": .int(target.maximum)], images: images,
            meta: live == nil ? [:] : ["analytics": "stories.live.stars"], configure: { content in
                _ = (content as? LoomScreenModal)?.screen.hostObject("paidReaction") { target }
                context.reactions.forceSendStarReactions?()
                context.starsContext.load(force: true)
            })
    }
}
