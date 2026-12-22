import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme

public final class PaidReactionTarget: LoomBoundLibrary {
    private let environment: LoomUIEnvironment, images: any LoomPeerAvatarSource
    private let message: EngineMessage?
    private let stream: EnginePeer?
    private let leaders: [GroupCallMessagesContext.TopStarsItem]
    private let react: ((Int) -> Void)?
    private weak var context: (any AccountContextProtocol)?
    private var sent = false
    public private(set) var peer: Peer?
    let maximum: Int

    public init?(_ arguments: LoomScreenArguments) {
        let message = arguments.native("message", as: Message.self).map { EngineMessage($0) }
        let live: (EnginePeer, [GroupCallMessagesContext.TopStarsItem], (Int) -> Void)? = arguments.native("live")
        guard let context = arguments.context, (message == nil) != (live == nil), let provider = context as? LoomUIContextProviding,
              let environment = InputDataUIHooks.shared.loomEnvironment(arguments.native("presentation") ?? theme) else { return nil }
        (self.context, self.environment) = (context, environment)
        images = LoomPeerAvatars.make(account: context.account, fallback: provider.loomImages, placeholderFont: { .avatar($0.width == 50 ? 18 : 13) })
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

    public func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.environment, screen.images) = (environment, images)
        screen.state.merge(["live": .bool(stream != nil), "maximum": .int(maximum)]) { $1 }
    }

    public func attach(_ screen: LoomScreenController) {
        context?.reactions.forceSendStarReactions?()
        context?.starsContext.load(force: true)
    }
}
