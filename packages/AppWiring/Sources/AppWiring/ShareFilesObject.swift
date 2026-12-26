import ChatModeTypes
import FeatureNavigation
import FeatureScreensUI
import Foundation
import InputDataUI
import InputView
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
    public override var hasFolders: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }
    public override var selectTopics: Bool { false }
    public override var messagesCount: Int { urls.count }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard !excludePeerIds.contains(peer.id), !peerIsChannelForum(peer) else { return false }
        return peer.canSendMessage(false)
    }

    static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        guard let peerId = peerIds.first else { return .complete() }
        let context = self.context
        let sizes = urls.map { ($0, Self.size(of: $0)) }
        return Signal { subscriber in
            let fits = sizes.filter { url, size in size.map { AppActions.perform(.featureFileSizeLimitExceed, context, $0) ?? true } ?? false }.map(\.0.path)
            if fits.isEmpty {
                if let largest = sizes.compactMap(\.1).max() { AppActions.perform(.featureShowPremiumLimit, context, (.uploadFile(Int(largest)), nil)) }
            } else {
                context.openChat(.peer(peerId), action: .files(list: fits, behavior: .automatic))
            }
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
