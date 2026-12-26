import AccountTestSupport
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class CopyProtectionBackendTests: XCTestCase {
    func testReadsOfAProtectedPrivateChatCarryNoPicture() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
        let backend = LoomTelegramEngineReadBackend(engine: chats.engine, accountManager: chats.manager, visibility: .single(visibility))
        func picture(_ message: Message) throws -> String? {
            let peer = telegramReadPeerKey(message.id.peerId), arguments = try XCTUnwrap(TelegramReadArguments(validating: .chatsLastMessages, values: [.string(peer), 1]))
            let page = try chats.value(Signal { subscriber in
                ActionDisposable(action: backend.start(.chatsLastMessages, arguments: arguments, emit: { subscriber.putNext($0) }, complete: { subscriber.putCompletion() }))
            } |> filter { $0.asList?.isEmpty == false })
            guard case let .record(record)? = page.asList?.first, case let .record(media)? = record["media"]?.asList?.first else { return "no picture record" }
            return media["image"]?.asString
        }
        XCTAssertEqual(try picture(chats.open), "photo:message:0:2:0:1")
        XCTAssertNil(try picture(chats.locked))
    }
}
