import XCTest
import LocalAgent
import Postbox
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
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func openedMediaBox() -> MediaBox {
        let box = MediaBox(basePath: directory.appendingPathComponent("media").path, isMainProcess: true)
        for storage in [box.storageBox, box.cacheStorageBox] {
            let ready = expectation(description: "Temporary media index opened")
            let opening = storage.get(ids: []).start(completed: { ready.fulfill() })
            wait(for: [ready], timeout: 10)
            opening.dispose()
        }
        return box
    }

    func testCompletedAccountResourceCannotSupplyAnAssistantVoice() throws {
        let box = openedMediaBox()
        let account = LocalFileMediaResource(fileId: 6504540529922901552)
        let accountAudio = Data("synthetic account audio".utf8)
        box.storeResourceData(account.id, data: accountAudio, synchronous: true)
        let voice = AIAssistantMediaCache.resource("voice-fixture.ogg")
        XCTAssertEqual(voice.id, AIAssistantMediaCache.resource("voice-fixture.ogg").id)
        XCTAssertNotEqual(voice.id, AIAssistantMediaCache.resource("voice-other.ogg").id)
        XCTAssertNotEqual(voice.id, account.id)
        XCTAssertNil(box.completedResourceStoragePath(voice))
        let speech = Data("synthetic assistant speech".utf8)
        AIAssistantMediaCache.store(speech, resource: voice, mediaBox: box, authorized: { true })
        XCTAssertEqual(MediaBoxContent.read(path: try XCTUnwrap(box.completedResourceStoragePath(account))), accountAudio)
        XCTAssertEqual(MediaBoxContent.read(path: try XCTUnwrap(box.completedResourceStoragePath(voice))), speech)
    }

    func testCopiesLeftByAnEarlierRunAreRemovedAtStart() throws {
        let box = openedMediaBox()
        let history = directory.appendingPathComponent("ai-assistant/chat")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        for name in ["voice-fixture.ogg", "file-fixture.png"] {
            try Data("encrypted".utf8).write(to: history.appendingPathComponent(name))
        }
        let account = LocalFileMediaResource(fileId: 6504540529922901552)
        box.storeResourceData(account.id, data: Data("account".utf8), synchronous: true)
        let leftovers = ["voice-fixture.ogg", "attachment:file-fixture.png", "thumbnail:file-fixture.png"].map(AIAssistantMediaCache.resource)
        for resource in leftovers {
            AIAssistantMediaCache.store(Data("plaintext".utf8), resource: resource, mediaBox: box, authorized: { true })
            XCTAssertNotNil(box.completedResourceStoragePath(resource))
        }
        AIAssistantMediaCache.removeLeftoverCopies(directory: directory.appendingPathComponent("ai-assistant"), mediaBox: box)
        let deadline = Date().addingTimeInterval(10)
        while leftovers.contains(where: { box.completedResourceStoragePath($0) != nil }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        for resource in leftovers {
            XCTAssertNil(box.completedResourceStoragePath(resource))
        }
        XCTAssertNotNil(box.completedResourceStoragePath(account))
    }
}
