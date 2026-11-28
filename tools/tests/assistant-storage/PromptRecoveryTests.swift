import XCTest
@testable import LocalAgent

private class RecoveryPeer {
    let displayTitle = "Selected account"
}
private final class TelegramUser: RecoveryPeer {
    let phone: String? = "+10000000000"
}
private enum AIAssistantChats { static let storageUnavailableText = "unavailable" }
private final class DraftRequest {
    var values: [String?] = []
    func set(_ text: String?) { values.append(text) }
}
private enum RecoveryPresentation {
    static var confirmation: ((Bool) -> Void)?
    static var information: String?
    static var errors = 0
}
private func verifyAlert(for window: NSObject, header: String, information: String, ok: String, successHandler: @escaping (Bool) -> Void) {
    RecoveryPresentation.information = information
    RecoveryPresentation.confirmation = successHandler
}
private func alert(for window: NSObject, info: String) { RecoveryPresentation.errors += 1 }

private final class RecoveryHarness {
    let history: AIAssistantHistory
    let accountPeer: RecoveryPeer = TelegramUser()
    let failedPromptKey = "ai_assistant_failed_prompt_0"
    let inputTextRequestValue = DraftRequest()
    init(directory: URL) { history = AIAssistantHistory(directory: directory) }
    func checkStorage() -> Bool { history.isStorageAvailable }
    func window() -> NSObject? { NSObject() }
    var hasRecoverableRequest: Bool { AIAssistantEncryptedStorage.hasLegacyPrompt(failedPromptKey, in: history.directory) }

__RECOVERY_METHOD__
}

final class AssistantPromptRecoveryUITests: XCTestCase {
    private var directory: URL!
    private var archive: URL { directory.appendingPathComponent("assistant-legacy-prompts.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("prompt-recovery-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        LocalAgentPasscodeGate.shared.setLocked(false)
        RecoveryPresentation.confirmation = nil
        RecoveryPresentation.information = nil
        RecoveryPresentation.errors = 0
        try AIAssistantEncryptedStorage.write(JSONEncoder().encode(["ai_assistant_failed_prompt_0": "private request"]), to: archive)
    }

    override func tearDown() {
        RecoveryPresentation.confirmation = nil
        AIAssistantHistory.flushAll()
        try? FileManager.default.removeItem(at: directory)
    }

    func testCancelPreservesUnassignedArchiveAndDoesNotWriteOrSend() throws {
        let harness = RecoveryHarness(directory: directory.appendingPathComponent("account-2/ai-assistant"))
        let before = try Data(contentsOf: archive)
        harness.recoverSavedRequest()
        XCTAssertTrue(RecoveryPresentation.information?.contains("Selected account") == true)
        XCTAssertTrue(RecoveryPresentation.information?.contains("+10000000000") == true)
        XCTAssertFalse(RecoveryPresentation.information?.contains("private request") == true)
        RecoveryPresentation.confirmation = nil
        XCTAssertEqual(try Data(contentsOf: archive), before)
        XCTAssertTrue(harness.inputTextRequestValue.values.isEmpty)
        XCTAssertTrue(harness.history.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.history.directory.appendingPathComponent("failed-prompt.txt").path))
    }

    func testConfirmationRecoversIntoDraftForReviewWithoutSending() throws {
        let harness = RecoveryHarness(directory: directory.appendingPathComponent("account-2/ai-assistant"))
        harness.recoverSavedRequest()
        try XCTUnwrap(RecoveryPresentation.confirmation)(true)
        XCTAssertEqual(harness.inputTextRequestValue.values, ["private request"])
        XCTAssertTrue(harness.history.records.isEmpty)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: harness.history.directory.appendingPathComponent("failed-prompt.txt")), Data("private request".utf8))
        XCTAssertFalse(AIAssistantEncryptedStorage.hasLegacyPrompt(harness.failedPromptKey, in: harness.history.directory))
    }

    func testConfirmationAfterLockDoesNotConsumeArchive() throws {
        let harness = RecoveryHarness(directory: directory.appendingPathComponent("account-2/ai-assistant"))
        let before = try Data(contentsOf: archive)
        harness.recoverSavedRequest()
        LocalAgentPasscodeGate.shared.setLocked(true)
        try XCTUnwrap(RecoveryPresentation.confirmation)(true)
        XCTAssertEqual(try Data(contentsOf: archive), before)
        XCTAssertTrue(harness.inputTextRequestValue.values.isEmpty)
        LocalAgentPasscodeGate.shared.setLocked(false)
    }
}
