import XCTest
@testable import HarnessCore

final class MemoryIndexTests: XCTestCase {
    static let concepts: [[String]] = [
        ["dog", "corgi", "pet", "puppy", "собака"],
        ["sushi", "food", "eat", "dinner", "restaurant"],
        ["berlin", "trip", "flight", "travel", "germany"],
        ["sister", "anna", "family", "brother"],
        ["work", "job", "office", "meeting"]
    ]

    static func fakeEmbedder(calls: @escaping ([String]) -> Void = { _ in }, fail: @escaping () -> Bool = { false }) -> Embedder {
        return Embedder(model: "fake-embed") { texts in
            calls(texts)
            if fail() {
                return .failure(HarnessFailure("out of credits"))
            }
            return .success(texts.map { text in
                let lowered = text.lowercased()
                return concepts.map { words in Float(words.filter { lowered.contains($0) }.count) } + [0.05]
            })
        }
    }

    func testMeaningFindsWhatKeywordsMiss() throws {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        _ = memory.remember("Has a corgi named Max", kind: .fact, source: "chat")
        _ = memory.remember("Loves sushi on Fridays", kind: .preference, source: "chat")
        _ = memory.remember("Anna is their sister", kind: .person, source: "chat")
        XCTAssertTrue(memory.search("what pet do I own").isEmpty)

        memory.index = MemoryIndex(url: nil, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder())
        XCTAssertEqual(memory.search("what pet do I own").map(\.text), ["Has a corgi named Max"])
        XCTAssertEqual(memory.search("собака").map(\.text), ["Has a corgi named Max"])
        XCTAssertEqual(memory.search("dinner ideas").map(\.text), ["Loves sushi on Fridays"])
        XCTAssertEqual(memory.search("Anna").first?.text, "Anna is their sister")
        XCTAssertEqual(memory.search("").count, 3)
        XCTAssertTrue(memory.search("quantum physics").isEmpty)
    }

    func testPastConversationsAndContextFromOtherChats() throws {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        memory.index = MemoryIndex(url: nil, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder())
        _ = memory.remember("Works at a design office", kind: .profile, source: "chat")
        memory.record(chat: "1-1", user: "Book me a flight to Berlin next Friday", reply: "Booked the 9:40 flight to Berlin.")
        memory.record(chat: "1-2", user: "Which sushi place was good?", reply: "Sushi Sei on Main Street.")
        memory.index?.waitForWarmUp()

        XCTAssertEqual(memory.searchConversations("when is my trip").map(\.chat), ["1-1"])
        XCTAssertTrue(memory.searchConversations("when is my trip", excluding: "1-1").isEmpty)
        XCTAssertTrue(memory.searchConversations("").isEmpty)

        let context = try XCTUnwrap(memory.context(for: "What should I pack for the travel to Germany?", chat: "1-9", includeMemories: true))
        XCTAssertTrue(context.contains("flight to Berlin"), context)
        XCTAssertFalse(context.contains("Sushi"), context)
        XCTAssertNil(memory.context(for: "What should I pack for the travel to Germany?", chat: "1-1", includeMemories: false))
        XCTAssertTrue(memory.context(for: "Any meeting at the office today?", chat: "1-9", includeMemories: true)?.contains("design office") == true)
        XCTAssertNil(memory.context(for: "Any meeting at the office today?", chat: "1-9", includeMemories: false))
        XCTAssertNil(memory.context(for: "/status", chat: "1-9", includeMemories: true))
        XCTAssertNil(memory.context(for: "hi", chat: "1-9", includeMemories: true))

        let handler = MemoryToolHandler(memory: memory) { .success(0) }
        let reply = handler.call("recall", body: Data("{\"query\": \"trip plans\"}".utf8))
        let object = try XCTUnwrap(reply.body["result"] as? [String: Any])
        XCTAssertEqual(object["search"] as? String, "meaning and words")
        XCTAssertEqual((object["conversations"] as? [[String: Any]])?.first?["chat"] as? String, "1-1")
    }

    func testVectorsAreCachedPersistedAndResetWhenTheModelChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("memory-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("memory-vectors.json")
        var embedded: [String] = []
        let index = MemoryIndex(url: url, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder(calls: { embedded += $0 }))
        XCTAssertEqual(index.similarities("pet", to: ["corgi", "sushi"])?.map { $0 > 0.5 }, [true, false])
        XCTAssertEqual(Set(embedded), ["pet", "corgi", "sushi"])
        embedded = []
        _ = index.similarities("pet", to: ["corgi"])
        XCTAssertTrue(embedded.isEmpty)
        index.flush()

        let reloaded = MemoryIndex(url: url, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder(calls: { embedded += $0 }))
        XCTAssertEqual(reloaded.count, 3)
        _ = reloaded.similarities("pet", to: ["corgi"])
        XCTAssertTrue(embedded.isEmpty)
        reloaded.prune(keeping: ["corgi"])
        XCTAssertEqual(reloaded.count, 1)

        reloaded.embedder = Embedder(model: "other-model", embed: MemoryIndexTests.fakeEmbedder().embed)
        XCTAssertEqual(reloaded.count, 0)
    }

    func testManyLookupsWriteTheVectorFileOnceInsteadOfEachTime() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("memory-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("memory-vectors.json")
        let index = MemoryIndex(url: url, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder())
        for word in ["pet", "dog", "cat", "food", "travel"] {
            _ = index.similarities(word, to: ["corgi", "sushi", word + " notes"])
        }
        XCTAssertEqual(index.writes, 0, "nothing is written while lookups keep coming")
        Thread.sleep(forTimeInterval: MemoryIndex.saveDelay + 0.5)
        XCTAssertEqual(index.writes, 1, "one write for the whole burst")
        XCTAssertEqual(MemoryIndex(url: url, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder()).count, index.count)
    }

    func testTheMessageIsEmbeddedEvenWhenManyMemoriesStillNeedVectors() throws {
        let index = MemoryIndex(url: nil, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder())
        let memories = (0 ..< MemoryIndex.maxPerSearch * 2).map { "memory number \($0)" }
        XCTAssertNotNil(index.similarities("pet", to: memories), "after a model switch the user's own message still makes the cut")
    }

    func testEveryMessageNoLongerRewritesTheWholeMemoryFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("memory.json")
        let memory = UserMemory(url: url, journal: Journal(url: nil))
        for index in 0 ..< 20 {
            memory.record(chat: "42", user: "message \(index)", reply: "reply \(index)")
        }
        XCTAssertEqual(memory.writes, 0, "a burst of messages is written once, not once per message")
        memory.flush()
        XCTAssertEqual(memory.writes, 1)
        XCTAssertEqual(UserMemory(url: url, journal: Journal(url: nil)).turns.count, 20, "nothing is lost")
    }

    func testFailuresFallBackToWordsAndCoolDown() throws {
        var calls = 0
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        memory.index = MemoryIndex(url: nil, journal: Journal(url: nil), embedder: MemoryIndexTests.fakeEmbedder(calls: { _ in calls += 1 }, fail: { true }))
        _ = memory.remember("Has a corgi named Max", kind: .fact, source: "chat")
        memory.index?.waitForWarmUp()
        XCTAssertEqual(memory.search("corgi").map(\.text), ["Has a corgi named Max"])
        XCTAssertTrue(memory.search("what pet do I own").isEmpty)
        XCTAssertEqual(calls, 1)
        XCTAssertNil(memory.context(for: "Tell me about my pet please", chat: "1-1", includeMemories: true))
    }

    func testSlowEmbeddingsNeverDelayAMessage() throws {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        memory.index = MemoryIndex(url: nil, journal: Journal(url: nil), embedder: Embedder(model: "slow") { texts in
            Thread.sleep(forTimeInterval: 2)
            return .success(texts.map { _ in [1] })
        })
        memory.record(chat: "1-1", user: "Book me a flight to Berlin", reply: "Done.")
        let saved = UserMemory.contextTimeout
        UserMemory.contextTimeout = 0.3
        defer { UserMemory.contextTimeout = saved }
        let started = Date()
        XCTAssertNil(memory.context(for: "What should I pack for Berlin?", chat: "1-2", includeMemories: true))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testEmbeddingsResponseAndConfig() throws {
        let body = Data("{\"data\": [{\"index\": 1, \"embedding\": [0, 1]}, {\"index\": 0, \"embedding\": [1, 0]}]}".utf8)
        XCTAssertEqual(try Embedder.parse(body, status: 200, count: 2).get(), [[1, 0], [0, 1]])
        XCTAssertThrowsError(try Embedder.parse(Data("{\"error\": {\"message\": \"no credits\"}}".utf8), status: 402, count: 1).get()) { error in
            XCTAssertEqual((error as? HarnessFailure)?.message, "no credits")
        }
        XCTAssertThrowsError(try Embedder.parse(body, status: 200, count: 3).get())

        var config = HarnessConfig.default
        XCTAssertEqual(config.resolvedEmbeddingModel, "nvidia/nemotron-3.5-embed-8b:free")
        try config.set("embeddingModel", "qwen/qwen3-embedding-8b")
        XCTAssertEqual(config.embedder(key: "k")?.model, "qwen/qwen3-embedding-8b")
        try config.set("embeddingModel", "off")
        XCTAssertNil(config.embedder(key: "k"))
        try config.set("embeddingModel", "default")
        try config.set("provider", "anthropic")
        XCTAssertNil(config.resolvedEmbeddingModel)
        XCTAssertEqual(LLMPolicy(defaultModel: "m", allowedModels: [], maxTokens: 10).decide(path: "/llm/v1/embeddings", method: "POST", body: Data("{}".utf8)), .forward(path: "embeddings", body: Data("{}".utf8), rewrittenModel: nil))
    }
}
