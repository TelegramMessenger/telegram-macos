import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramCallsCore
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram

enum CallRatingLoomLibrary {
    static func make(context: any AccountContextProtocol, callId: CallId, userInitiated: Bool, isVideo: Bool) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("callRating.wait") { args, call in
            guard args.count == 2 else { return }
            let event = args[0].text
            let stars = args[1]
            delay(0.15, closure: {
                call.send(event, [stars])
            })
        }
        libraries.implementAction("callRating.openFeedback") { args, _ in
            guard let stars = args.first?.asInt else { return }
            DispatchQueue.main.async {
                _ = LoomScreens.open("calls.feedback", context: context, state: CallFeedbackLoom.state(callId: callId, starsCount: stars, userInitiated: userInitiated, isVideo: isVideo), presentation: .modal)
            }
        }
        libraries.implementAction("callRating.rate") { args, _ in
            guard let stars = args.first?.asInt else { return }
            DispatchQueue.main.async {
                _ = rateCallAndSendLogs(context: context, callId: callId, starsCount: stars, comment: "", userInitiated: userInitiated, includeLogs: false).start()
            }
        }
        return libraries
    }
}

public func rateCallAndSendLogs(context: any AccountContextProtocol, callId: CallId, starsCount: Int, comment: String, userInitiated: Bool, includeLogs: Bool) -> Signal<Void, NoError> {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(4244000))
    
    let rate = context.engine.calls.rateCall(callId: callId, starsCount: Int32(starsCount), comment: comment, userInitiated: userInitiated)
    if includeLogs {
        let id = arc4random64()
        let name = "\(callId.id)_\(callId.accessHash).log.json"
        let path = callLogsPath(account: context.account) + "/" + name
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: path, randomId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
        let message = EnqueueMessage.message(text: comment, attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        return rate
            |> then(enqueueMessages(account: context.account, peerId: peerId, messages: [message])
                |> mapToSignal({ _ -> Signal<Void, NoError> in
                    return .single(Void())
                }))
    } else if !comment.isEmpty {
        return rate
        |> then(enqueueMessages(account: context.account, peerId: peerId, messages: [.message(text: comment, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
                |> mapToSignal({ _ -> Signal<Void, NoError> in
                    return .single(Void())
                }))
    } else {
        return rate
    }
}
