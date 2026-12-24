import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

func personId(_ id: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

func bot(_ id: Int64, username: String? = nil, webApp: Bool = true) -> EnginePeer {
    EnginePeer(TelegramUser(id: personId(id), accessHash: nil, firstName: "Bot \(id)", lastName: nil, username: username, phone: nil, photo: [],
                            botInfo: BotUserInfo(flags: webApp ? [.hasWebApp] : [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

enum Outcome<Value, Failure> {
    case value(Value), failed(Failure), completed
}

extension XCTestCase {
    func outcome<Value, Failure>(_ signal: Signal<Value, Failure>, line: UInt = #line) -> Outcome<Value, Failure> {
        let done = expectation(description: "finished")
        let result = Atomic<Outcome<Value, Failure>>(value: .completed)
        let disposable = signal.start(next: { value in _ = result.swap(.value(value)) }, error: { error in _ = result.swap(.failed(error)); done.fulfill() }, completed: { done.fulfill() })
        wait(for: [done], timeout: 10)
        disposable.dispose()
        return result.with { $0 }
    }
}
