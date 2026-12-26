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
        let context = self.context
        let sizes = urls.compactMap { url in (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber).map { (url.path, $0.int64Value) } }
        guard let largest = sizes.map(\.1).max() else {
            return .fail(translate(key: "AIAssistant.ChatContents.CouldNotReadFile", [urls.map(\.lastPathComponent).joined(separator: ", ")]))
        }
        return Signal { subscriber in
            let fits = sizes.filter { AppActions.perform(.featureFileSizeLimitExceed, context, $0.1) ?? true }.map(\.0)
            if fits.isEmpty {
                AppActions.perform(.featureShowPremiumLimit, context, (.uploadFile(Int(largest)), nil))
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
