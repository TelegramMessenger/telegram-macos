import XCTest
import CommonCrypto
@testable import LocalAgent

final class AIAssistantLockReviewTests: LocalAgentTestCase {
    private var directory: URL!
    private let key = Data(repeating: 0x31, count: 32)

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-review-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        AIAssistantTestStorage.configure(directory)
    }

    override func tearDown() {
        AIAssistantEncryptedStorage.setLocked(false)
        try? FileManager.default.removeItem(at: directory)
    }

    private func spinMain(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func hmac(_ data: Data, key: Data) -> Data {
        var result = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        result.withUnsafeMutableBytes { output in
            key.withUnsafeBytes { secret in
                data.withUnsafeBytes { input in
                    CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), secret.baseAddress, key.count, input.baseAddress, data.count, output.baseAddress)
                }
            }
        }
        return result
    }

    private func legacySealed(_ plain: Data, namespace: String) -> Data {
        let fileKey = hmac(Data(("telegram-assistant-storage-v1" + namespace).utf8), key: key)
        let encryptionKey = hmac(Data("encryption".utf8), key: fileKey)
        let iv = Data(repeating: 0x07, count: kCCBlockSizeAES128)
        var output = Data(count: plain.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        _ = output.withUnsafeMutableBytes { out in
            plain.withUnsafeBytes { input in
                encryptionKey.withUnsafeBytes { secret in
                    iv.withUnsafeBytes { vector in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), secret.baseAddress, encryptionKey.count, vector.baseAddress, input.baseAddress, plain.count, out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        output.count = written
        let payload = Data("TGASSISTENC000001".utf8) + iv + output
        return payload + hmac(payload, key: hmac(Data("authentication".utf8), key: fileKey))
    }

    func testPlaintextPlantedAfterMigrationIsRefusedAndKept() throws {
        let conversation = directory.appendingPathComponent("conversation")
        try AIAssistantEncryptedStorage.write(Data("good".utf8), to: conversation.appendingPathComponent("history.json"))
        AIAssistantEncryptedStorage.migrate(directory: conversation)
        XCTAssertTrue(FileManager.default.fileExists(atPath: conversation.appendingPathComponent(AIAssistantEncryptedStorage.migratedMarkerName).path))
        let planted = conversation.appendingPathComponent("web-planted.html")
        try Data("<script>planted</script>".utf8).write(to: planted)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: planted))
        XCTAssertEqual(try Data(contentsOf: planted), Data("<script>planted</script>".utf8))
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: conversation.appendingPathComponent("history.json")), Data("good".utf8))
    }

    func testLegacyPlaintextStillMigratesBeforeTheDirectoryIsMarked() throws {
        let conversation = directory.appendingPathComponent("legacy")
        try FileManager.default.createDirectory(at: conversation, withIntermediateDirectories: true)
        try Data("legacy".utf8).write(to: conversation.appendingPathComponent("history.json"))
        AIAssistantEncryptedStorage.migrate(directory: conversation)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: conversation.appendingPathComponent("history.json")), Data("legacy".utf8))
        XCTAssertTrue(try Data(contentsOf: conversation.appendingPathComponent("history.json")).starts(with: Data("TGASSISTENC000002".utf8)))
    }

    func testSwappedFilesInOneDirectoryFailAuthentication() throws {
        let first = directory.appendingPathComponent("file-a.txt")
        let second = directory.appendingPathComponent("file-b.txt")
        try AIAssistantEncryptedStorage.write(Data("first".utf8), to: first)
        try AIAssistantEncryptedStorage.write(Data("second".utf8), to: second)
        let firstBytes = try Data(contentsOf: first)
        try Data(contentsOf: second).write(to: first)
        try firstBytes.write(to: second)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: first))
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: second))
    }

    func testCurrentFormatReadsWithoutRewritingAndTheBackgroundPassUpgradesIt() throws {
        let folder = directory.appendingPathComponent("account-7/ai-assistant")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("history.json")
        let legacy = legacySealed(Data("existing".utf8), namespace: "/account-7/ai-assistant")
        try legacy.write(to: file)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: file), legacy)
        AIAssistantEncryptedStorage.migrateAccounts(in: directory)
        XCTAssertTrue(try Data(contentsOf: file).starts(with: Data("TGASSISTENC000002".utf8)))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: file.path))[.modificationDate] as? Date, stamp)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), Data("existing".utf8))
    }

    func testDamagedCopyOfAFileStaysReadable() throws {
        let file = directory.appendingPathComponent("history.json")
        try AIAssistantEncryptedStorage.write(Data("kept".utf8), to: file)
        let copy = directory.appendingPathComponent("history.damaged-1700000000-2.json")
        try FileManager.default.copyItem(at: file, to: copy)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: copy), Data("kept".utf8))
    }

    func testMigrationSweepsStagingFilesOncePerProcess() throws {
        let conversation = directory.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: conversation, withIntermediateDirectories: true)
        let staged = conversation.appendingPathComponent(".encrypted-" + UUID().uuidString)
        try Data("partial".utf8).write(to: staged)
        AIAssistantEncryptedStorage.migrate(directory: conversation)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        try Data("partial".utf8).write(to: staged)
        AIAssistantEncryptedStorage.migrate(directory: conversation)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
    }

    func testStorageLockIsReportedSeparatelyFromAMissingKey() {
        let history = AIAssistantHistory(directory: directory.appendingPathComponent("chat"))
        XCTAssertTrue(history.isStorageAvailable)
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertTrue(AIAssistantEncryptedStorage.isLocked)
        XCTAssertFalse(history.isStorageAvailable)
        AIAssistantEncryptedStorage.setLocked(false)
        let unknown = AIAssistantHistory(directory: FileManager.default.temporaryDirectory.appendingPathComponent("assistant-unconfigured-\(UUID().uuidString)"))
        XCTAssertFalse(unknown.isStorageAvailable)
        XCTAssertFalse(AIAssistantEncryptedStorage.isLocked)
    }

    func testUnreadableAssistantFileCannotBeAcknowledgedAsACaption() {
        let service = LocalAgentActionService(inbox: AIAssistantLockedInbox())
        service.onAssistantMessage = { _, _, _, _, _ in XCTFail("Unreadable attachment was accepted") }
        XCTAssertThrowsError(try service.receiveAssistantMessage(["chat": "1", "text": "A voice note", "file": ["data": "invalid"]]).get())
    }

    func testAssistantMessageWhileLockedIsQueuedAndDeliveredAfterUnlock() throws {
        let service = LocalAgentActionService(inbox: AIAssistantLockedInbox())
        var received: [String] = []
        var agentMessages = 0
        service.onAssistantMessage = { text, _, _, _, _ in received.append(text) }
        service.onAgentMessage = { _ in agentMessages += 1 }
        AIAssistantEncryptedStorage.setLocked(true)
        let plain = try service.receiveAssistantMessage(["chat": "1", "text": "while locked"]).get() as? [String: Bool]
        let agent = try service.receiveAssistantMessage(["chat": "1", "text": "from agent", "agent": 5]).get() as? [String: Bool]
        XCTAssertEqual(plain, ["queued": true])
        XCTAssertEqual(agent, ["queued": true])
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(agentMessages, 0)
        AIAssistantEncryptedStorage.setLocked(false)
        spinMain { received.count == 1 && agentMessages == 1 }
        XCTAssertEqual(received, ["while locked"])
        XCTAssertEqual(agentMessages, 1)
        let after = try service.receiveAssistantMessage(["chat": "1", "text": "unlocked"]).get() as? [String: Bool]
        XCTAssertEqual(after, ["delivered": true])
        XCTAssertEqual(received, ["while locked", "unlocked"])
    }

    func testRelockBeforeDeliveryKeepsTheMessageQueued() {
        let inbox = AIAssistantLockedInbox()
        var delivered = 0
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertEqual(inbox.whenUnlocked { delivered += 1 }, .queued)
        AIAssistantEncryptedStorage.setLocked(false)
        AIAssistantEncryptedStorage.setLocked(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(delivered, 0)
        XCTAssertEqual(inbox.count, 1)
        AIAssistantEncryptedStorage.setLocked(false)
        spinMain { delivered == 1 }
        XCTAssertEqual(delivered, 1)
    }

    func testAccountSwitchKeepsRequestsAuthorizedOnlyByTheLockState() throws {
        let gate = LocalAgentPasscodeGate(locked: false)
        let first = FakeEnvironment()
        let background = FakeEnvironment()
        let second = FakeEnvironment()
        for environment in [first, background, second] {
            environment.passcodeGate = gate
        }
        let service = LocalAgentActionService()
        service.client = LocalAgentClient(socketPath: NSTemporaryDirectory() + "absent-\(UUID().uuidString).sock", requirement: nil)
        let allow = { LocalAgentPermissions() }
        service.start(environment: first, account: "100", permissions: allow)
        service.attach(background: background, account: "200", permissions: allow)
        defer { service.stop() }
        let foreground = try service.dispatcher(forChat: "100-1").get().authorizedDispatcher()
        let other = try service.dispatcher(forChat: "200-1").get().authorizedDispatcher()
        let assistantRequest = LocalAgentOperationAccess(gates: [gate])
        service.stop()
        service.start(environment: second, account: "300", permissions: allow)
        XCTAssertTrue(assistantRequest.isValid, "an assistant chat request survives the switch")
        guard case .failure(.passcodeLocked) = foreground.perform(action: "list_chats", params: [:]) else {
            return XCTFail("the replaced dispatcher's operations stay revoked")
        }
        guard case .failure(.passcodeLocked) = other.perform(action: "list_chats", params: [:]) else {
            return XCTFail("stop() revokes background dispatchers too")
        }
        gate.setLocked(true)
        gate.setLocked(false)
        XCTAssertFalse(assistantRequest.isValid, "a lock still revokes it")
    }

    func testLockedInboxRefusesBeyondItsLimitsAndDrainsOneDeliveryPerTurn() {
        let inbox = AIAssistantLockedInbox(countLimit: 2, byteLimit: 100)
        var delivered: [Int] = []
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertEqual(inbox.whenUnlocked(bytes: 60) { delivered.append(1) }, .queued)
        XCTAssertEqual(inbox.whenUnlocked(bytes: 60) { delivered.append(2) }, .full)
        XCTAssertEqual(inbox.whenUnlocked(bytes: 10) { delivered.append(3) }, .queued)
        XCTAssertEqual(inbox.whenUnlocked(bytes: 1) { delivered.append(4) }, .full)
        XCTAssertEqual(inbox.count, 2)
        XCTAssertEqual(inbox.bytes, 70)
        AIAssistantEncryptedStorage.setLocked(false)
        var between: [Int]?
        DispatchQueue.main.async { between = delivered }
        spinMain { delivered.count == 2 && between != nil }
        XCTAssertEqual(between, [1], "other main-thread work runs between deliveries")
        XCTAssertEqual(delivered, [1, 3])
        XCTAssertEqual(inbox.bytes, 0)
    }

    func testHeldMessagesOfARemovedAccountAreDropped() {
        let inbox = AIAssistantLockedInbox()
        var delivered: [Int64] = []
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertEqual(inbox.whenUnlocked(bytes: 1, account: 7) { delivered.append(7) }, .queued)
        XCTAssertEqual(inbox.whenUnlocked(bytes: 1, account: 8) { delivered.append(8) }, .queued)
        inbox.hold(account: 7) { delivered.append(70) }
        LocalAgentAccountLifecycle.accountsRemoved([7])
        XCTAssertEqual(inbox.count, 1)
        AIAssistantEncryptedStorage.setLocked(false)
        spinMain { !delivered.isEmpty }
        XCTAssertEqual(delivered, [8])
        AIAssistantEncryptedStorage.setLocked(true)
        inbox.hold(account: 9) { delivered.append(9) }
        LocalAgentAccountLifecycle.accountsRemoved(nil)
        XCTAssertEqual(inbox.count, 0)
    }

    func testANewMessageWaitsBehindHeldOnesAfterUnlock() {
        let inbox = AIAssistantLockedInbox()
        var delivered: [Int] = []
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertEqual(inbox.whenUnlocked { delivered.append(1) }, .queued)
        AIAssistantEncryptedStorage.setLocked(false)
        XCTAssertEqual(inbox.whenUnlocked { delivered.append(2) }, .queued)
        XCTAssertTrue(delivered.isEmpty)
        spinMain { delivered.count == 2 }
        XCTAssertEqual(delivered, [1, 2])
    }

    func testRemovingAnAccountRevokesOnlyItsAssistantRequests() throws {
        let defaults = UserDefaults(suiteName: "account-gate-\(UUID().uuidString)")!
        let service = AIAssistantService(defaults: defaults, passcodeGate: LocalAgentPasscodeGate(locked: false), makeClient: { LocalAgentClient(socketPath: NSTemporaryDirectory() + "absent-\(UUID().uuidString).sock", requirement: nil) })
        func run(_ account: Int64, _ body: @escaping () -> Void) -> Result<Bool, LocalAgentError> {
            var result: Result<Bool, LocalAgentError>?
            let done = expectation(description: "request \(account)")
            _ = service.perform(account: account) { _ -> Result<Bool, LocalAgentError> in
                body()
                return .success(true)
            }.start(next: { result = .success($0) }, error: { result = .failure($0); done.fulfill() }, completed: { done.fulfill() })
            wait(for: [done], timeout: 2)
            return result ?? .failure(.stopped)
        }
        XCTAssertEqual(run(41, { LocalAgentAccountLifecycle.accountsRemoved([41]) }), .failure(.agent(LocalAgentActionError.passcodeLocked.text)))
        XCTAssertEqual(run(42, { LocalAgentAccountLifecycle.accountsRemoved([41]) }), .success(true))
        XCTAssertEqual(run(41, {}), .success(true), "a fresh login of the same account works again")
    }

    func testFullInboxAnswersTheHarnessWithTheLockError() throws {
        guard case .failure(.passcodeLocked) = LocalAgentActionService.answer(.full) else {
            return XCTFail("a full inbox must not claim the message was queued")
        }
        XCTAssertEqual(try LocalAgentActionService.answer(.queued).get() as? [String: Bool], ["queued": true])
    }

    func testRestoredMediaIsRestoredAgainAfterUnlock() {
        let tracker = AIAssistantRestoreTracker()
        XCTAssertTrue(tracker.insert("voice-1.ogg"))
        XCTAssertFalse(tracker.insert("voice-1.ogg"))
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertTrue(tracker.contains("voice-1.ogg"))
        AIAssistantEncryptedStorage.setLocked(false)
        XCTAssertFalse(tracker.contains("voice-1.ogg"))
        XCTAssertTrue(tracker.insert("voice-1.ogg"))
    }
}

final class LocalAgentScreenLockTests: LocalAgentTestCase {
    func testSessionStateDecidesTheScreenLock() {
        XCTAssertTrue(LocalAgentScreenLock.isLocked(session: nil))
        XCTAssertTrue(LocalAgentScreenLock.isLocked(session: ["CGSSessionScreenIsLocked": true, "kCGSSessionOnConsoleKey": true]))
        XCTAssertFalse(LocalAgentScreenLock.isLocked(session: ["kCGSSessionOnConsoleKey": false]))
        XCTAssertFalse(LocalAgentScreenLock.isLocked(session: ["kCGSSessionOnConsoleKey": true]))
        XCTAssertFalse(LocalAgentScreenLock.isLocked(session: ["CGSSessionScreenIsLocked": false, "kCGSSessionOnConsoleKey": true]))
    }

    func testSessionReturnKeepsCheckingUntilTheScreenUnlocks() {
        var checks = 0
        let unlocked = expectation(description: "unlocked")
        LocalAgentScreenLock.whenUnlocked(attempts: 10, interval: 0.01, queue: .main, isLocked: {
            checks += 1
            return checks < 3
        }, unlocked: { unlocked.fulfill() })
        wait(for: [unlocked], timeout: 2)
        XCTAssertEqual(checks, 3)
    }
}
