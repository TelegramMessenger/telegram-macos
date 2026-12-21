import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public var inlineResults: LoomInlineResults<ChatContextResultCollection> {
        LoomInlineResults { [engine] query, update, complete in
            let results = engine.messages.requestChatContextResults(botId: PeerId(query.bot), peerId: PeerId(query.chat), query: query.text, offset: query.offset)
            let subscription = results.start(next: { response in
                update(response.map {
                    let page = $0.results
                    return .init(ids: page.results.map(\.id), next: query.next(page.nextOffset), attachment: page)
                })
            }, error: { _ in complete() }, completed: complete)
            return subscription.dispose
        }
    }
}
