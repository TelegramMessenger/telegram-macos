import LoomCore
import LoomTelegramAPI
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomTranslateSessionTests: XCTestCase {
    private final class Host: LoomTranslateHost {
        let translateInputMode = false, translateIsRichMessage = false
        let translateConfigMode = "alternative", translateText = "text"
        let translateEntities: [Any] = [], translateBlocks: [(String, [Any])] = [("text", [])]
        let translateMessageId: (peerId: Int64, namespace: Int32, id: Int32)? = nil
        let translateAlwaysUsePeerId: Int64? = nil
        let translateRichPage: Any? = nil
        var sources: [String?] = []

        func translateAlternative(text: String, from: String?, to: String, done: @escaping (String?, String?) -> Void) -> () -> Void {
            sources.append(from)
            done(from ?? "bg", "from \(from ?? "auto")")
            return {}
        }
        func translatePrepare(width: Double, collapsed: Double, minimum: Double) -> Double? { nil }
        func translateSetPage(_ page: Any?) {}
        func translateDisplayEntities(_ entities: [Any]) -> Value { .list([]) }
        func translatePlainPreview(_ page: Any) -> (String, [Any]) { ("", []) }
        func translateObserveSettings(_ update: @escaping (String, String?, Bool, Any?, Value) -> Void) -> () -> Void { {} }
        func translateClearSettings() {}
        func translateCloudStyle(mode: String, language: String, emojify: Bool, ref: Any?) -> Any? { nil }
        func translateCopy(text: String, entities: [Any]) {}
        func translateApply(send: Bool, text: String, entities: [Any], page: Any?) {}
        func translateTone(_ tone: String) {}
        func translateEntireChat() {}
        func translateOpenCocoon() {}
        func translateEditStyle(_ style: Any?, done: @escaping (Int64?, Bool) -> Void) {}
    }

    func testAnotherSourceLanguageTranslatesAgain() throws {
        let host = Host()
        let session = LoomTranslateSession(engine: { fatalError("The alternative translation does not use the engine") }, host: host)
        var results: [Value] = []
        let call = LoomCall { _, values in results.append(values[1]) }
        for (revision, source) in [Value.null, "ru", "bg", .null].enumerated() {
            session.perform(try XCTUnwrap(LoomActionRequest(.translateRequest, [.int(revision), "translate", source, "en", "", .null, false])), call, { _ in { nil } })
        }
        XCTAssertEqual(host.sources, [nil, "ru"])
        XCTAssertEqual(results, ["from auto", "from ru", "from auto", "from auto"])
    }
}
