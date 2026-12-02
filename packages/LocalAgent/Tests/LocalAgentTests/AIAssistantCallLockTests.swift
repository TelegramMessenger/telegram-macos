import XCTest
@testable import LocalAgent

final class AIAssistantCallTranscriptionTests: LocalAgentTestCase {
    private let queue = DispatchQueue(label: "call-transcription-tests")

    override func setUp() {
        AIAssistantCallTranscription.retryPause = 0
    }

    override func tearDown() {
        AIAssistantCallTranscription.retryPause = 20
    }

    private func chunk(_ index: Int) -> AIAssistantCallChunk {
        return AIAssistantCallChunk(url: URL(fileURLWithPath: "/dev/null/\(index)"), start: Double(index), seconds: 1, speaker: nil)
    }

    private func settle() {
        queue.sync {}
    }

    func testChunksRecordedWhileLockedAreTranscribedOnlyAfterUnlock() {
        let gate = LocalAgentPasscodeGate(locked: true)
        var attempted: [Double] = []
        var finished: [String?] = []
        let transcription = AIAssistantCallTranscription(gate: gate, queue: queue, attempt: { item in
            attempted.append(item.chunk.start)
            return .done
        }, finished: { finished.append($0) })
        transcription.add(chunk(1), speaker: nil)
        transcription.add(chunk(2), speaker: "You")
        transcription.finish()
        settle()
        XCTAssertTrue(attempted.isEmpty)
        XCTAssertTrue(finished.isEmpty)
        gate.setLocked(false)
        settle()
        settle()
        XCTAssertEqual(attempted, [1, 2])
        XCTAssertEqual(finished.count, 1)
    }

    func testLockDuringCompletionWaitsForUnlockInsteadOfDelivering() {
        let gate = LocalAgentPasscodeGate(locked: false)
        var calls = 0
        var finished = 0
        let transcription = AIAssistantCallTranscription(gate: gate, queue: queue, attempt: { _ in
            calls += 1
            if calls == 1 {
                gate.setLocked(true)
                return .deferred
            }
            return .done
        }, finished: { _ in finished += 1 })
        transcription.add(chunk(1), speaker: nil)
        transcription.finish()
        settle()
        XCTAssertEqual(finished, 0)
        gate.setLocked(false)
        settle()
        settle()
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(finished, 1)
    }

    func testCancelledCallDropsDeferredWorkAfterUnlock() {
        let gate = LocalAgentPasscodeGate(locked: true)
        var attempted = 0
        var finished = 0
        let transcription = AIAssistantCallTranscription(gate: gate, queue: queue, attempt: { _ in
            attempted += 1
            return .done
        }, finished: { _ in finished += 1 })
        transcription.add(chunk(1), speaker: nil)
        transcription.finish()
        transcription.cancel()
        settle()
        gate.setLocked(false)
        settle()
        settle()
        XCTAssertEqual(attempted, 0)
        XCTAssertEqual(finished, 0)
    }

    func testFailedChunksAreRetriedAtTheEndAndTheLastFailureIsReported() {
        let gate = LocalAgentPasscodeGate(locked: false)
        var reported: [String?] = []
        let transcription = AIAssistantCallTranscription(gate: gate, queue: queue, attempt: { _ in .failed("offline") }, finished: { reported.append($0) })
        transcription.add(chunk(1), speaker: nil)
        transcription.finish()
        settle()
        XCTAssertEqual(reported, ["offline"])
    }

    func testRetriedDeliveryKeepsTheTranscriptionError() {
        let gate = LocalAgentPasscodeGate(locked: false)
        var reported: [String?] = []
        let transcription = AIAssistantCallTranscription(gate: gate, queue: queue, attempt: { _ in .failed("offline") }, finished: { reported.append($0) })
        transcription.add(chunk(1), speaker: nil)
        transcription.finish()
        settle()
        transcription.retryDelivery(after: 0)
        let done = expectation(description: "retried")
        queue.asyncAfter(deadline: .now() + 0.05) { done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(reported, ["offline", "offline"])
    }

    func testDeliveryCanBeRetriedAfterItFoundStorageLocked() {
        let gate = LocalAgentPasscodeGate(locked: false)
        var finished = 0
        let transcription = AIAssistantCallTranscription(gate: gate, queue: queue, attempt: { _ in .done }, finished: { _ in finished += 1 })
        transcription.finish()
        settle()
        XCTAssertEqual(finished, 1)
        transcription.retryDelivery(after: 0)
        let done = expectation(description: "retried")
        queue.asyncAfter(deadline: .now() + 0.05) { done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(finished, 2)
    }

    func testTranscriptionRequestIsNotSentWhileLocked() {
        let client = LocalAgentClient(socketPath: NSTemporaryDirectory() + "absent-\(UUID().uuidString).sock", requirement: nil)
        let locked = client.transcribe(audio: Data([1, 2, 3]), languages: ["en"], gate: LocalAgentPasscodeGate(locked: true))
        guard case let .failure(error) = locked else {
            return XCTFail("a locked transcription must not succeed")
        }
        XCTAssertTrue(error.isPasscodeLocked)
        guard case let .failure(open) = client.transcribe(audio: Data([1, 2, 3]), languages: ["en"], gate: LocalAgentPasscodeGate(locked: false)) else {
            return XCTFail("nothing serves the socket")
        }
        XCTAssertFalse(open.isPasscodeLocked)
    }
}

final class LocalAgentUsageLockTests: LocalAgentTestCase {
    func testUsageIsKeptAndNotSentWhileLocked() {
        let gate = LocalAgentPasscodeGate(locked: true)
        var clients = 0
        let collector = LocalAgentUsageCollector(isLearning: { true }, makeClient: {
            clients += 1
            return LocalAgentClient(socketPath: NSTemporaryDirectory() + "absent-\(UUID().uuidString).sock", requirement: nil)
        }, passcodeGate: gate)
        collector.recordChat(name: "Private chat", type: .private)
        collector.flushNow()
        XCTAssertEqual(clients, 0)
        gate.setLocked(false)
        collector.flushNow()
        XCTAssertEqual(clients, 1)
        collector.flushNow()
        XCTAssertEqual(clients, 2, "the event is still buffered after the failed send")
    }
}

final class AIAssistantCallAudioTests: LocalAgentTestCase {
    private var base: URL!
    private var previousBase: URL!

    override func setUp() {
        previousBase = AIAssistantCallAudio.base
        AIAssistantCallAudio.removeSession()
        base = FileManager.default.temporaryDirectory.appendingPathComponent("call-audio-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        AIAssistantCallAudio.base = base
    }

    override func tearDown() {
        AIAssistantCallAudio.removeSession()
        AIAssistantCallAudio.base = previousBase
        try? FileManager.default.removeItem(at: base)
    }

    private func permissions(_ url: URL) -> Int? {
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
    }

    func testCallAudioLivesInPrivateFoldersOfThisProcess() throws {
        let call = try AIAssistantCallAudio.makeDirectory()
        XCTAssertEqual(permissions(AIAssistantCallAudio.root), 0o700)
        XCTAssertEqual(permissions(call.deletingLastPathComponent()), 0o700)
        XCTAssertEqual(permissions(call), 0o700)
        XCTAssertTrue(call.deletingLastPathComponent().lastPathComponent.hasPrefix("\(getpid())-"))
        AIAssistantCallAudio.release(call)
        XCTAssertFalse(FileManager.default.fileExists(atPath: call.path))
    }

    func testLockRemovesOnlyAudioNoCallIsUsing() throws {
        let recording = try AIAssistantCallAudio.makeDirectory()
        let stray = recording.deletingLastPathComponent().appendingPathComponent("call-stray")
        try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: recording.appendingPathComponent("chunk-0001.wav"))
        AIAssistantCallAudio.removeUnused()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stray.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recording.appendingPathComponent("chunk-0001.wav").path))
    }

    func testLaunchSweepRemovesAudioOfDeadProcessesAndOldLegacyFolders() throws {
        let manager = FileManager.default
        let root = AIAssistantCallAudio.root
        let dead = root.appendingPathComponent("99999999-dead")
        let alive = root.appendingPathComponent("1-launchd")
        let oldLegacy = base.appendingPathComponent("ai-assistant-call-old")
        let freshLegacy = base.appendingPathComponent("ai-assistant-live-fresh")
        for directory in [dead, alive, oldLegacy, freshLegacy] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try manager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: oldLegacy.path)
        AIAssistantCallAudio.sweep()
        XCTAssertFalse(manager.fileExists(atPath: dead.path))
        XCTAssertTrue(manager.fileExists(atPath: alive.path))
        XCTAssertFalse(manager.fileExists(atPath: oldLegacy.path))
        XCTAssertTrue(manager.fileExists(atPath: freshLegacy.path))
    }

    func testLaunchSweepRunsOffTheCallingThreadWithTheBaseItWasGiven() throws {
        let manager = FileManager.default
        let dead = AIAssistantCallAudio.root.appendingPathComponent("99999998-dead")
        let oldLegacy = base.appendingPathComponent("ai-assistant-live-old")
        for directory in [dead, oldLegacy] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try manager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: oldLegacy.path)
        let release = AIAssistantCallAudio.holdSweeps()
        AIAssistantCallAudio.scheduleSweep(base: base)
        let other = manager.temporaryDirectory.appendingPathComponent("call-audio-other-\(UUID().uuidString)")
        AIAssistantCallAudio.base = other
        XCTAssertTrue(manager.fileExists(atPath: dead.path))
        XCTAssertTrue(manager.fileExists(atPath: oldLegacy.path))
        release()
        AIAssistantCallAudio.waitForSweeps()
        AIAssistantCallAudio.base = base
        XCTAssertFalse(manager.fileExists(atPath: dead.path))
        XCTAssertFalse(manager.fileExists(atPath: oldLegacy.path))
    }

    func testSweepOfALargeDirectoryRemovesOnlyStaleLegacyAudio() throws {
        let manager = FileManager.default
        for index in 0 ..< 500 {
            manager.createFile(atPath: base.appendingPathComponent("unrelated-\(index)").path, contents: nil)
        }
        let oldCall = base.appendingPathComponent("ai-assistant-call-old")
        let oldOther = base.appendingPathComponent("ai-assistant-other-old")
        let freshCall = base.appendingPathComponent("ai-assistant-call-fresh")
        for directory in [oldCall, oldOther, freshCall] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for directory in [oldCall, oldOther] {
            try manager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: directory.path)
        }
        AIAssistantCallAudio.sweep(base: base)
        XCTAssertFalse(manager.fileExists(atPath: oldCall.path))
        XCTAssertTrue(manager.fileExists(atPath: oldOther.path))
        XCTAssertTrue(manager.fileExists(atPath: freshCall.path))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: base.path).filter { $0.hasPrefix("unrelated-") }.count, 500)
    }

    func testStorageLockClearsUnusedCallAudio() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("call-audio-storage-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        defer {
            AIAssistantEncryptedStorage.setLocked(false)
            try? FileManager.default.removeItem(at: directory)
        }
        let recording = try AIAssistantCallAudio.makeDirectory()
        let finished = try AIAssistantCallAudio.makeDirectory()
        AIAssistantCallAudio.release(finished)
        let stray = recording.deletingLastPathComponent().appendingPathComponent("call-left")
        try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stray.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recording.path))
    }
}
