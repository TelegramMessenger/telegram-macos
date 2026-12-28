import ChatModeTypes
import FeatureNavigation
import FeatureScreensUI
import Foundation
import InputDataUI
import InputView
import Localization
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public final class ShareFilesObject: ShareObject {
    public let urls: [URL]

    public init(_ context: any AccountContextProtocol, urls: [URL]) {
        self.urls = urls
        super.init(context, limit: 1)
    }

    public override var multipleSelection: Bool { false }
    public override var mutableSelection: Bool { false }
    public override var hasInteraction: Bool { false }
    public override var hasFolders: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }
    public override var selectTopics: Bool { false }
    public override var messagesCount: Int { urls.count }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool { !peerIsChannelForum(peer) && super.possibilityPerformTo(peer) }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        guard let peerId = peerIds.first else { return .complete() }
        return Signal { [context, urls] subscriber in
            context.openChat(.peer(peerId), action: .files(list: urls.map(\.path), behavior: .automatic))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.mainQueue())
    }

    @discardableResult
    public static func present(_ urls: [URL], in context: any AccountContextProtocol, window: PlatformWindow? = nil) -> Bool {
        guard !urls.isEmpty else { return false }
        return LoomScreens.present("share.modal", context: context, native: ["share": ShareFilesObject(context, urls: urls)], window: window ?? context.window) != nil
    }
}
