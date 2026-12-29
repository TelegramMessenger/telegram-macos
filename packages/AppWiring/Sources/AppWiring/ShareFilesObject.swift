import ChatModeTypes
import FeatureNavigation
import FeatureScreensUI
import Foundation
import InputDataUI
import InputView
import Localization
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public final class ShareFilesObject: ShareChatPicker {
    public let urls: [URL]

    public init(_ context: any AccountContextProtocol, urls: [URL]) { self.urls = urls; super.init(context, limit: 1) }

    public override var multipleSelection: Bool { false }
    public override var mutableSelection: Bool { false }
    public override var hasInteraction: Bool { false }
    public override var selectTopics: Bool { false }
    public override var messagesCount: Int { urls.count }

    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { !peerIsChannelForum(peer) && super.possibilityPerformTo(peer) }

    public override func perform(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<Never, String> {
        guard let peerId = peerIds.first else { return .complete() }
        return pickedFiles(urls) |> deliverOnMainQueue |> castError(String.self) |> mapToSignal { [context, urls] files in
            let read = files.compactMap { $0 }.filter { !$0.isEmpty }
            if read.isEmpty { return .fail(refusedFilesTexts(Array(zip(urls, files))).joined(separator: "\n")) }
            guard read.contains(where: { AppActions.perform(.featureFileSizeLimitExceed, context, $0.size) != false }) else {
                return .fail(translate(key: "App.MaxFileSizeNew", [String.prettySized(with: context.limit(.uploadBytes), afterDot: 0, round: true)]))
            }
            var busy = false
            context.openChat(.peer(peerId), action: .files(list: urls.map(\.path), behavior: .automatic), onBusy: { busy = true })
            return busy ? .fail(translate(key: "Share.ChatBusy", [])) : .complete()
        }
    }

    @discardableResult public static func present(_ urls: [URL], in context: any AccountContextProtocol, window: PlatformWindow? = nil) -> Bool {
        guard !urls.isEmpty else { return false }
        return LoomScreens.present("share.modal", context: context, native: ["share": ShareFilesObject(context, urls: urls)], window: window ?? context.window) != nil
    }
}
