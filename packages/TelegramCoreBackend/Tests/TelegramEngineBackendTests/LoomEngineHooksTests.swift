import AccountTestSupport
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomEngineHooksTests: XCTestCase {
    private final class Session {}
    private let call = LoomCall(trust: .app) { _, _ in }, id = PeerId(5)

    func testASessionBelongsToOneHostAndGoesWithIt() throws {
        let table = LoomSessionTable<Session>(), other = Session()
        var host: Session? = Session()
        weak var session: Session?
        func open(_ host: Session) {
            let made = Session()
            session = made
            table.setObject(made, forKey: host)
        }
        open(try XCTUnwrap(host))
        XCTAssertNotNil(session)
        XCTAssertTrue(table.object(forKey: try XCTUnwrap(host)) === session)
        XCTAssertNil(table.object(forKey: other))
        host = nil
        table.setObject(Session(), forKey: other)
        XCTAssertNil(session)
        XCTAssertNotNil(table.object(forKey: other))
        table.removeObject(forKey: other)
        XCTAssertNil(table.object(forKey: other))
        for _ in 0 ..< 100 {
            table.setObject(Session(), forKey: Session())
            XCTAssertNil(table.object(forKey: Session()))
        }
    }

    func testConfigurationValuesKeepTheirKindAndTheirLimits() {
        let deep = (0 ..< 9).reduce(JSON.bool(true)) { value, _ in .array([value]) }
        let config = JSON.dictionary(["yes": .bool(true), "no": .bool(false), "one": .number(1), "zero": .number(0), "half": .number(-0.5), "endless": .number(.infinity), "large": .number(9.1e15), "null": .null, "deep": deep,
                                      "text": .string(String(repeating: "я", count: 5000)), "list": .array((0 ..< 300).map { .number(Double($0)) }), "record": .dictionary(["on": .bool(true)])])
        func value(_ key: String) -> Value { LoomAppDataRecords.json(config[key], depth: 0) }
        XCTAssertEqual(["yes", "no", "one", "zero", "half", "endless", "large", "null", "missing"].map(value), [true, false, 1, 0, .double(-0.5), .null, .double(9.1e15), .null, .null])
        XCTAssertEqual(value("text").asString?.count, 4096)
        XCTAssertEqual(value("list").asList, (0 ..< 256).map { .int($0) })
        XCTAssertEqual(value("record"), ["on": true])
        XCTAssertEqual(value("deep"), (0 ..< 8).reduce(Value.null) { value, _ in .list([value]) })
    }

    func testReadsWithoutAHostStayEmpty() {
        let hooks = LoomAppDataAccountHooks(visibility: .never()), file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 7), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "", size: nil, attributes: [], alternativeRepresentations: [])
        let nothing: [Any?] = [hooks.context, hooks.features, hooks.accountManager, hooks.hostObject("dialogs", call), hooks.host("settings.sidebar", call), hooks.joinRequests(call), hooks.passwordFlow(call), hooks.stickerFile("sticker:7", call)]
        XCTAssertTrue(nothing.allSatisfy { $0 == nil })
        XCTAssertEqual([id.avatarName, hooks.savedAvatarName(id), file.stickerName, hooks.secretText("password", call)], ["peer:5", "peer:5", "sticker:7", ""])
        var answers: [String] = []
        _ = hooks.activeAccounts.start(next: { answers.append("accounts \($0.count)") })
        _ = hooks.pending(.single("kept"), call).start(next: { answers.append("pending \($0?.asString ?? "")") })
        _ = hooks.pendingUpgrade(.single(id)).start(next: { answers.append("upgrade \($0 == PeerId(5))") })
        XCTAssertEqual(answers, ["accounts 0", "pending kept", "upgrade true"])
    }

    func testNamesComeFromTheHostOnceItIsThere() {
        let original = LoomTelegramReadHooks.peerDisplayTitle
        defer { LoomTelegramReadHooks.peerDisplayTitle = original }
        XCTAssertEqual([peer("Ada", "Byron"), peer(nil, nil)].map(\.displayTitle), ["Ada Byron", PeerDisplayRule.title(peer(nil, nil))])
        XCTAssertNotEqual(peer(nil, nil).displayTitle, "+1", "an account without names is a deleted account, whatever its phone number is")
        XCTAssertEqual(LoomTelegramReadHooks.peerDisplayLetters(peer("Ada", "Byron")), ["A", "B"])
        LoomTelegramReadHooks.peerDisplayTitle = { _ in "Deleted Account" }
        XCTAssertEqual(peer(nil, nil).displayTitle, "Deleted Account")
    }

    func testAnActionWithoutAHostIsReportedAndNeverConfirmed() {
        let original = LoomAppDataAccountHooks.unset, hooks = LoomAppDataAccountHooks(visibility: .never())
        let logs = NSTemporaryDirectory() + "engine-hooks-tests-log", logger = Logger(rootPath: logs, basePath: logs)
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        defer { LoomAppDataAccountHooks.unset = original }
        var missing: [String] = [], confirmed: Bool?
        LoomAppDataAccountHooks.unset = { name, _ in missing.append(name) }
        hooks.confirmClearHistory(id, call) { confirmed = $0 }
        hooks.requestPassword("", "", call) { _ in XCTFail("a password was checked"); return .complete() }
        hooks.pickCommunityChat("", [], "", call).dispose()
        hooks.block(id, true, call)
        hooks.deleteHiddenSpace(call)
        hooks.openPeer(id, call)
        XCTAssertEqual(confirmed, false)
        XCTAssertEqual(missing, ["confirmClearHistory", "requestPassword", "pickCommunityChat", "block", "deleteHiddenSpace", "openPeer"])
        LoomAppDataAccountHooks.unset = original
        var failure: Value?
        hooks.requestPassword("", "", LoomCall(token: LoomCallToken { if case let .failure(error) = $0 { failure = error.value } }) { _, _ in }) { _ in .complete() }
        XCTAssertEqual(failure, "unavailable")
    }

    func testThePageAnswersItsReadsOnEveryRoute() throws {
        final class Page: LoomPageBackend {
            func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
                emit(LoomAppDataUpdate(.string(read.operation.rawValue)))
                return {}
            }
            func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }
            func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }
        }
        let chats = try PrivateChats(), page = Page()
        defer { chats.close() }
        var hooks = LoomAppDataAccountHooks(visibility: .never()), answers: [Value] = []
        hooks.hostObject = { name, _ in name == "page" ? page : nil }
        let backend = LoomAppDataAccountBackend(engine: chats.engine, hooks: hooks)
        _ = backend.startScoped(try XCTUnwrap(LoomReadRequest(.shareFolders, [])), call) { answers.append($0) }
        _ = backend.startScoped(try XCTUnwrap(LoomReadRequest(.ledger, [])), for: call) { answers.append($0.value) }
        XCTAssertEqual(answers, ["share.folders", "payments.ledger"])
    }

    private func peer(_ first: String?, _ last: String?) -> Peer {
        TelegramUser(id: id, accessHash: nil, firstName: first, lastName: last, username: nil, phone: "+1", photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
