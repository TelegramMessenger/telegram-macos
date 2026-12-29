import XCTest
import AccountTestSupport
import LocalAgent
import TelegramCore
@testable import AIAssistantUI

final class AIAssistantMediaCacheTests: XCTestCase {
    private var directory: URL!
    private var wasLocked = false

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        wasLocked = LocalAgentPasscodeGate.shared.isLocked
        LocalAgentPasscodeGate.shared.setLocked(false)
    }

    override func tearDown() {
        LocalAgentPasscodeGate.shared.setLocked(wasLocked)
        OfflineAccount.removeAccountDirectory(directory)
        super.tearDown()
    }

    private func openedEngine() throws -> TelegramEngine {
        TelegramEngine(account: try OfflineAccount.open(at: directory.appendingPathComponent("account").path).account)
    }

    func testCompletedAccountResourceCannotSupplyAnAssistantVoice() throws {
        let engine = try openedEngine()
        let account = LocalFileMediaResource(fileId: 6504540529922901552)
        let accountAudio = Data("synthetic account audio".utf8)
        engine.resources.storeResourceData(id: EngineMediaResource.Id(account.id), data: accountAudio, synchronous: true)
        let voice = AIAssistantMediaCache.resource("voice-fixture.ogg")
        XCTAssertEqual(voice.id, AIAssistantMediaCache.resource("voice-fixture.ogg").id)
        XCTAssertNotEqual(voice.id, AIAssistantMediaCache.resource("voice-other.ogg").id)
        XCTAssertNotEqual(voice.id, account.id)
        XCTAssertNil(engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(voice.id)))
        let speech = Data("synthetic assistant speech".utf8)
        AIAssistantMediaCache.store(speech, resource: voice, engine: engine, authorized: { true })
        XCTAssertEqual(EngineMediaBoxContent.read(path: try XCTUnwrap(engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(account.id)))), accountAudio)
        XCTAssertEqual(EngineMediaBoxContent.read(path: try XCTUnwrap(engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(voice.id)))), speech)
    }

    func testCopiesLeftByAnEarlierRunAreRemovedAtStart() throws {
        let engine = try openedEngine()
        let history = directory.appendingPathComponent("ai-assistant/chat")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        for name in ["voice-fixture.ogg", "file-fixture.png"] {
            try Data("encrypted".utf8).write(to: history.appendingPathComponent(name))
        }
        let account = LocalFileMediaResource(fileId: 6504540529922901552)
        engine.resources.storeResourceData(id: EngineMediaResource.Id(account.id), data: Data("account".utf8), synchronous: true)
        let leftovers = ["voice-fixture.ogg", "attachment:file-fixture.png", "thumbnail:file-fixture.png"].map(AIAssistantMediaCache.resource)
        for resource in leftovers {
            AIAssistantMediaCache.store(Data("plaintext".utf8), resource: resource, engine: engine, authorized: { true })
            XCTAssertNotNil(engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(resource.id)))
        }
        AIAssistantMediaCache.removeLeftoverCopies(directory: directory.appendingPathComponent("ai-assistant"), engine: engine)
        let deadline = Date().addingTimeInterval(10)
        while leftovers.contains(where: { engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id($0.id)) != nil }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        for resource in leftovers {
            XCTAssertNil(engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(resource.id)))
        }
        XCTAssertNotNil(engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(account.id)))
    }
}
