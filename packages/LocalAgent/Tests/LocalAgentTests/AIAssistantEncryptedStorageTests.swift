import XCTest
@testable import LocalAgent

final class AIAssistantEncryptedStorageTests: LocalAgentTestCase {
    private var directory: URL!
    private let key = Data(repeating: 0x31, count: 32)

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-security-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: key, legacyPreferences: nil)
        AIAssistantEncryptedStorage.setLocked(false)
        AIAssistantHistory.flushAll()
        try? FileManager.default.removeItem(at: directory)
    }

    func testLegacyHistoryMigratesWithoutChangingMessagesOrIDs() throws {
        let file = directory.appendingPathComponent("history.json")
        let records = [AIAssistantRecord(id: 7, outgoing: true, text: "private legacy text", date: 123)]
        let legacy = try JSONEncoder().encode(records)
        try legacy.write(to: file)
        let reopened = AIAssistantHistory(directory: directory)
        XCTAssertEqual(reopened.records, records)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), legacy)
        let ciphertext = try Data(contentsOf: file)
        XCTAssertNil(ciphertext.range(of: Data("private legacy text".utf8)))
        XCTAssertEqual(AIAssistantHistory(directory: directory).records, records)
        XCTAssertEqual(try Data(contentsOf: file), ciphertext)
    }

    func testEveryCiphertextByteIsAuthenticatedIncludingTheHeader() throws {
        let file = directory.appendingPathComponent("history.json")
        try AIAssistantEncryptedStorage.write(Data("sensitive".utf8), to: file)
        let original = try Data(contentsOf: file)
        for index in original.indices {
            var changed = original
            changed[index] ^= 1
            try changed.write(to: file)
            XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: file), "byte \(index)")
            XCTAssertThrowsError(try AIAssistantEncryptedStorage.write(Data("replacement".utf8), to: file), "byte \(index)")
            XCTAssertEqual(try Data(contentsOf: file), changed)
        }
        try original.write(to: file)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), Data("sensitive".utf8))
    }

    func testWrongKeyCannotOverwriteHistoryOrCreateReplacementConversations() throws {
        let store = AIAssistantConversations(directory: directory)
        let conversation = store.create(title: "Secret project")
        let folder = store.historyDirectory(conversation.id)
        AIAssistantHistory(directory: folder).append(outgoing: true, text: "original")
        AIAssistantHistory.flushAll()
        let file = folder.appendingPathComponent("history.json")
        let before = try Data(contentsOf: file)
        AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: Data(repeating: 0x61, count: 32), legacyPreferences: nil)
        let inaccessible = AIAssistantHistory(directory: folder)
        XCTAssertFalse(inaccessible.isBlank)
        inaccessible.append(outgoing: true, text: "must not replace original")
        inaccessible.clear()
        AIAssistantHistory.flushAll()
        let unavailable = AIAssistantConversations(directory: directory)
        XCTAssertNil(unavailable.createUnselected(title: "new", agent: 1))
        XCTAssertFalse(unavailable.delete(conversation.id))
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(AIAssistantDamagedFile.copies(of: file).isEmpty)
        AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: key, legacyPreferences: nil)
        XCTAssertTrue(inaccessible.reloadIfUnavailable())
        XCTAssertEqual(inaccessible.records.map(\.text), ["original"])
        XCTAssertTrue(unavailable.reloadIfUnavailable())
        XCTAssertEqual(unavailable.conversation(conversation.id)?.title, "Secret project")
        XCTAssertEqual(AIAssistantHistory(directory: folder).records.map(\.text), ["original"])
    }

    func testMissingKeyNeverMigratesOrWritesPlaintext() throws {
        let other = directory.deletingLastPathComponent().appendingPathComponent("unconfigured-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: other) }
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let file = other.appendingPathComponent("history.json")
        let plaintext = Data("[]".utf8)
        try plaintext.write(to: file)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: file))
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.write(Data("new".utf8), to: file))
        XCTAssertEqual(try Data(contentsOf: file), plaintext)
    }

    func testPendingHistoryWriteSurvivesLockAndRetriesAfterUnlock() throws {
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "first")
        AIAssistantHistory.flushAll()
        AIAssistantEncryptedStorage.setLocked(true)
        history.append(outgoing: true, text: "second")
        AIAssistantHistory.flushAll()
        AIAssistantEncryptedStorage.setLocked(false)
        AIAssistantHistory.flushAll()
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.map(\.text), ["first", "second"])
    }

    func testStoresOpenedWhileLockedRecoverExistingConversationsAndMessages() throws {
        let conversations = AIAssistantConversations(directory: directory)
        let conversation = conversations.create(title: "Existing conversation")
        let folder = conversations.historyDirectory(conversation.id)
        AIAssistantHistory(directory: folder).append(outgoing: true, text: "Existing message")
        AIAssistantHistory.flushAll()
        let historyFile = folder.appendingPathComponent("history.json")
        let original = try Data(contentsOf: historyFile)
        AIAssistantEncryptedStorage.setLocked(true)
        let reopenedConversations = AIAssistantConversations(directory: directory)
        let reopenedHistory = AIAssistantHistory(directory: folder)
        XCTAssertFalse(reopenedConversations.isStorageAvailable)
        XCTAssertFalse(reopenedHistory.isStorageAvailable)
        XCTAssertNil(reopenedConversations.createUnselected(title: "Must not overwrite", agent: 42))
        reopenedHistory.clear()
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try Data(contentsOf: historyFile), original)
        AIAssistantEncryptedStorage.setLocked(false)
        XCTAssertTrue(reopenedConversations.reloadIfUnavailable())
        XCTAssertTrue(reopenedHistory.reloadIfUnavailable())
        XCTAssertEqual(reopenedConversations.conversation(conversation.id)?.title, "Existing conversation")
        XCTAssertEqual(reopenedHistory.records.map(\.text), ["Existing message"])
    }

    func testFreshStoresRecoverAfterInitialKeyConfigurationWithoutRelaunch() throws {
        let fresh = directory.deletingLastPathComponent().appendingPathComponent("unconfigured-bootstrap-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fresh) }
        let conversations = AIAssistantConversations(directory: fresh)
        let history = AIAssistantHistory(directory: fresh.appendingPathComponent("chat-1"))
        XCTAssertFalse(conversations.isStorageAvailable)
        XCTAssertFalse(history.isStorageAvailable)
        AIAssistantEncryptedStorage.configure(rootDirectory: fresh, key: key, legacyPreferences: nil)
        AIAssistantEncryptedStorage.setLocked(false)
        XCTAssertTrue(conversations.reloadIfUnavailable())
        XCTAssertTrue(history.reloadIfUnavailable())
        XCTAssertNotNil(conversations.createUnselected(title: "After unlock", agent: 42))
        history.append(outgoing: true, text: "After unlock")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(AIAssistantHistory(directory: history.directory).records.map(\.text), ["After unlock"])
    }

    func testCorruptCiphertextStaysRecoverableWithoutBlankReplacement() throws {
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "original")
        AIAssistantHistory.flushAll()
        let file = directory.appendingPathComponent("history.json")
        var broken = try Data(contentsOf: file)
        broken[broken.count - 2] ^= 3
        try broken.write(to: file)
        let reopened = AIAssistantHistory(directory: directory)
        XCTAssertFalse(reopened.isBlank)
        reopened.append(outgoing: false, text: "new")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try Data(contentsOf: file), broken)
        XCTAssertTrue(AIAssistantDamagedFile.copies(of: file).isEmpty)
    }

    func testLegacyRecoveryCopiesAndWidgetFilesAreEncryptedTogether() throws {
        let copy = directory.appendingPathComponent("history.damaged-1.json")
        let attachment = directory.appendingPathComponent("file-old.txt")
        try Data("{malformed sensitive content".utf8).write(to: copy)
        try Data("private attachment".utf8).write(to: attachment)
        _ = AIAssistantConversations(directory: directory)
        for file in [copy, attachment] {
            XCTAssertTrue(try Data(contentsOf: file).starts(with: Data("TGASSISTENC".utf8)))
        }
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: copy), Data("{malformed sensitive content".utf8))
    }

    func testInterruptedMigrationStageDoesNotReplaceTheLegacySource() throws {
        let file = directory.appendingPathComponent("history.json")
        let legacy = Data("[]".utf8)
        try legacy.write(to: file)
        let stage = directory.appendingPathComponent(".encrypted-interrupted")
        try Data("interrupted ciphertext".utf8).write(to: stage)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), legacy)
        XCTAssertEqual(try Data(contentsOf: stage), Data("interrupted ciphertext".utf8))
        XCTAssertEqual(AIAssistantHistory(directory: directory).records, [])
    }

    func testAccountKeysAreIsolatedAndAProfileMoveKeepsAccess() throws {
        let accountA = directory.appendingPathComponent("account-a")
        let accountB = directory.appendingPathComponent("account-b")
        let first = accountA.appendingPathComponent("history.json")
        try AIAssistantEncryptedStorage.write(Data("first account".utf8), to: first)
        try FileManager.default.createDirectory(at: accountB, withIntermediateDirectories: true)
        let second = accountB.appendingPathComponent("history.json")
        try FileManager.default.copyItem(at: first, to: second)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: second))
        let moved = directory.deletingLastPathComponent().appendingPathComponent("moved-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: moved) }
        try FileManager.default.copyItem(at: directory, to: moved)
        AIAssistantEncryptedStorage.configure(rootDirectory: moved, key: key, legacyPreferences: nil)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: moved.appendingPathComponent("account-a/history.json")), Data("first account".utf8))
    }

    func testAttachmentsKeepNamesAndContentAndDecryptedCacheIsRemovedOnLock() throws {
        let history = AIAssistantHistory(directory: directory)
        let data = Data("private document".utf8)
        let name = try XCTUnwrap(history.storeAttachment(data, name: "report.txt"))
        let attachment = AIAssistantRecord.Attachment(fileName: name, name: "report.txt", mimeType: "text/plain", size: Int64(data.count))
        let url = history.namedAttachmentURL(attachment)
        XCTAssertEqual(url.lastPathComponent, "report.txt")
        XCTAssertEqual(try Data(contentsOf: url), data)
        XCTAssertNotEqual(try Data(contentsOf: directory.appendingPathComponent(name)), data)
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.attachmentURL(attachment).path))
        AIAssistantEncryptedStorage.setLocked(false)
        XCTAssertEqual(try Data(contentsOf: history.namedAttachmentURL(attachment)), data)
    }

    func testWidgetStateRejectsUnavailableStateAndRetriesWithoutDataLoss() throws {
        let page = "web-1.html"
        let store = LocalWebWidgetStateStore(directory: directory)
        XCTAssertTrue(store.apply([["op": "set", "key": "private", "value": "kept"]], forPage: page))
        store.flush()
        AIAssistantEncryptedStorage.setLocked(true)
        let reopened = LocalWebWidgetStateStore(directory: directory)
        XCTAssertFalse(reopened.apply([["op": "set", "key": "new", "value": "lost"]], forPage: page))
        AIAssistantEncryptedStorage.setLocked(false)
        XCTAssertEqual(reopened.state(forPage: page), ["private": "kept"])
        XCTAssertTrue(reopened.apply([["op": "set", "key": "next", "value": "saved"]], forPage: page))
        reopened.flush()
        XCTAssertEqual(LocalWebWidgetStateStore(directory: directory).state(forPage: page), ["private": "kept", "next": "saved"])
    }

    func testFailedMigrationKeepsSourceAndCanRetry() throws {
        let file = directory.appendingPathComponent("history.json")
        let plaintext = Data("[]".utf8)
        try plaintext.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: file))
        XCTAssertEqual(try Data(contentsOf: file), plaintext)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), plaintext)
        XCTAssertNotEqual(try Data(contentsOf: file), plaintext)
    }

    func testAuditMigrationDropsContentButPreservesActionMetadata() throws {
        let url = directory.appendingPathComponent("audit.log")
        let legacy = "{\"date\":\"2026-01-01T00:00:00Z\",\"action\":\"send_message\",\"chat\":\"private recipient\",\"detail\":\"secret message\",\"chatKey\":\"chat:1\",\"agent\":7,\"source\":\"assistant\",\"outcome\":\"blocked\",\"error\":\"private chat title\"}\n"
        try Data(legacy.utf8).write(to: url)
        let log = AIAgentAuditLog(url: url)
        let entry = try XCTUnwrap(log.all.first)
        XCTAssertEqual(entry.action, "send_message")
        XCTAssertEqual(entry.chatKey, "chat:1")
        XCTAssertEqual(entry.agent, 7)
        XCTAssertEqual(entry.outcome, .blocked)
        XCTAssertNil(entry.detail)
        let stored = try String(contentsOf: url)
        XCTAssertFalse(stored.contains("secret"))
        XCTAssertFalse(stored.contains("private"))
        log.append(AIAgentAuditEntry(action: "send_message", chat: "private", detail: "secret", chatKey: nil, agent: nil, source: "assistant", outcome: .failed, error: "sensitive failure"))
        XCTAssertFalse(try String(contentsOf: url).contains("secret"))
        XCTAssertFalse(try String(contentsOf: url).contains("sensitive"))
        XCTAssertEqual(log.all.count, 2)
    }
    func testRandomIVAndPrivateFilePermissions() throws {
        let file = directory.appendingPathComponent("private.json")
        let data = Data("sensitive data".utf8)
        try AIAssistantEncryptedStorage.write(data, to: file)
        let first = try Data(contentsOf: file)
        try AIAssistantEncryptedStorage.write(data, to: file)
        XCTAssertNotEqual(try Data(contentsOf: file), first)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), data)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testSymlinksCannotReadOrReplaceOtherFiles() throws {
        let original = directory.appendingPathComponent("source.json")
        try Data("secret source".utf8).write(to: original)
        let link = directory.appendingPathComponent("history.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: link))
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.write(Data("replaced".utf8), to: link))
        XCTAssertEqual(try String(contentsOf: original), "secret source")
    }

    func testMaterializedAttachmentReflectsUpdatedEncryptedContent() throws {
        let file = directory.appendingPathComponent("file-current.txt")
        try AIAssistantEncryptedStorage.write(Data("first".utf8), to: file)
        let materialized = AIAssistantEncryptedStorage.materializedURL(for: file)
        XCTAssertEqual(try String(contentsOf: materialized), "first")
        try AIAssistantEncryptedStorage.write(Data("second".utf8), to: file)
        XCTAssertEqual(AIAssistantEncryptedStorage.materializedURL(for: file), materialized)
        XCTAssertEqual(try String(contentsOf: materialized), "second")
    }

    func testBackgroundMigrationIncludesUnopenedAccountsAndLeavesOtherFilesAlone() throws {
        let account = directory.appendingPathComponent("account-123")
        let assistant = account.appendingPathComponent("ai-assistant/chat-9")
        try FileManager.default.createDirectory(at: assistant, withIntermediateDirectories: true)
        let history = assistant.appendingPathComponent("history.json")
        let hooks = account.appendingPathComponent("agent-hook-events.json")
        let unrelated = account.appendingPathComponent("other.json")
        for file in [history, hooks, unrelated] { try Data("legacy private content".utf8).write(to: file) }
        AIAssistantEncryptedStorage.setLocked(true)
        AIAssistantEncryptedStorage.migrateAccounts(in: directory)
        XCTAssertEqual(try String(contentsOf: history), "legacy private content")
        AIAssistantEncryptedStorage.setLocked(false)
        let migrated = expectation(description: "background account migration")
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if (try? Data(contentsOf: history).starts(with: Data("TGASSISTENC".utf8))) == true,
                   (try? Data(contentsOf: hooks).starts(with: Data("TGASSISTENC".utf8))) == true {
                    migrated.fulfill()
                    return
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        wait(for: [migrated], timeout: 6)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: history), Data("legacy private content".utf8))
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: hooks), Data("legacy private content".utf8))
        XCTAssertEqual(try String(contentsOf: unrelated), "legacy private content")
    }

    func testLegacyPromptArchiveMergesBeforeRemovingPreferencesAndPreservesLookup() throws {
        let suite = "assistant-legacy-prompts-\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let first = "ai_assistant_failed_prompt_1"
        let second = "ai_assistant_failed_prompt_2"
        preferences.set("old first", forKey: first)
        preferences.set("unrelated", forKey: "other")
        try AIAssistantEncryptedStorage.migrateLegacyPreferences(preferences, rootDirectory: directory)
        XCTAssertNil(preferences.string(forKey: first))
        preferences.set("updated first", forKey: first)
        preferences.set("second account ownership unknown", forKey: second)
        try AIAssistantEncryptedStorage.migrateLegacyPreferences(preferences, rootDirectory: directory)
        let archive = directory.appendingPathComponent("assistant-legacy-prompts.json")
        let stored = try JSONDecoder().decode([String: String].self, from: AIAssistantEncryptedStorage.read(from: archive))
        XCTAssertEqual(stored, [first: "updated first", second: "second account ownership unknown"])
        XCTAssertNil(try Data(contentsOf: archive).range(of: Data("updated first".utf8)))
        XCTAssertEqual(preferences.string(forKey: "other"), "unrelated")
        let target = directory.appendingPathComponent("account-1/ai-assistant/chat-1/failed-prompt.txt")
        XCTAssertEqual(try AIAssistantEncryptedStorage.recoverLegacyPrompt(first, to: target, confirmed: true), "updated first")
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: target), Data("updated first".utf8))
        let remaining = try JSONDecoder().decode([String: String].self, from: AIAssistantEncryptedStorage.read(from: archive))
        XCTAssertEqual(remaining, [second: "second account ownership unknown"])
    }

    func testLegacyPromptMigrationFailureKeepsPreferencesAndRetries() throws {
        let suite = "assistant-legacy-prompts-\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let name = "ai_assistant_failed_prompt_4"
        preferences.set("pending request", forKey: name)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.migrateLegacyPreferences(preferences, rootDirectory: directory))
        XCTAssertEqual(preferences.string(forKey: name), "pending request")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try AIAssistantEncryptedStorage.migrateLegacyPreferences(preferences, rootDirectory: directory)
        XCTAssertNil(preferences.string(forKey: name))
        XCTAssertEqual(try AIAssistantEncryptedStorage.recoverLegacyPrompt(name, to: directory.appendingPathComponent("chat-4/failed-prompt.txt"), confirmed: true), "pending request")
    }

    func testUnreadableLegacyPromptArchiveDoesNotDeleteNewPreferences() throws {
        let suite = "assistant-legacy-prompts-\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let archive = directory.appendingPathComponent("assistant-legacy-prompts.json")
        try AIAssistantEncryptedStorage.write(Data("bad archive".utf8), to: archive)
        let before = try Data(contentsOf: archive)
        preferences.set("keep this", forKey: "ai_assistant_failed_prompt_5")
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.migrateLegacyPreferences(preferences, rootDirectory: directory))
        XCTAssertEqual(preferences.string(forKey: "ai_assistant_failed_prompt_5"), "keep this")
        XCTAssertEqual(try Data(contentsOf: archive), before)
    }

    func testLegacyPromptRecoveryRequiresConfirmationAndPreservesAStoredNewerRequest() throws {
        let name = "ai_assistant_failed_prompt_0"
        let archive = directory.appendingPathComponent("assistant-legacy-prompts.json")
        let payload = try JSONEncoder().encode([name: "unassigned private prompt"])
        try AIAssistantEncryptedStorage.write(payload, to: archive)
        let before = try Data(contentsOf: archive)
        let target = directory.appendingPathComponent("account-2/ai-assistant/failed-prompt.txt")
        XCTAssertTrue(AIAssistantEncryptedStorage.hasLegacyPrompt(name, in: target.deletingLastPathComponent()))
        XCTAssertNil(try AIAssistantEncryptedStorage.recoverLegacyPrompt(name, to: target, confirmed: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(try Data(contentsOf: archive), before)
        try AIAssistantEncryptedStorage.write(Data("newer request".utf8), to: target)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.recoverLegacyPrompt(name, to: target, confirmed: true))
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: target), Data("newer request".utf8))
        XCTAssertEqual(try Data(contentsOf: archive), before)
    }

    func testPendingWidgetClearPreservesEncryptedDataUntilTheKeyIsAvailable() throws {
        let page = "web-clear.html"
        let file = directory.appendingPathComponent("web-clear.state.json")
        let store = LocalWebWidgetStateStore(directory: directory)
        for unavailable in ["locked", "wrong key"] {
            XCTAssertTrue(store.apply([["op": "set", "key": "original", "value": "private"]], forPage: page))
            store.flush()
            let before = try Data(contentsOf: file)
            if unavailable == "locked" {
                AIAssistantEncryptedStorage.setLocked(true)
            } else {
                AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: Data(repeating: 0x72, count: 32), legacyPreferences: nil)
            }
            XCTAssertTrue(store.apply([["op": "clear"]], forPage: page))
            store.flush()
            XCTAssertEqual(try Data(contentsOf: file), before, unavailable)
            AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: key, legacyPreferences: nil)
            AIAssistantEncryptedStorage.setLocked(false)
            store.flush()
            XCTAssertEqual(LocalWebWidgetStateStore(directory: directory).state(forPage: page), [:])
            let stored = try XCTUnwrap(LocalWebWidgetState.decode(try AIAssistantEncryptedStorage.read(from: file)))
            XCTAssertTrue(stored.values.isEmpty)
            XCTAssertFalse(stored.legacy)
        }
    }

    func testReplacingTheProfileKeyInvalidatesDecryptedFiles() throws {
        let file = directory.appendingPathComponent("file-private.txt")
        try AIAssistantEncryptedStorage.write(Data("private attachment".utf8), to: file)
        let materialized = AIAssistantEncryptedStorage.materializedURL(for: file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: materialized.path))
        AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: key, legacyPreferences: nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: materialized.path))
        AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: Data(repeating: 0x65, count: 32), legacyPreferences: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: materialized.path))
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: file))
    }

}
