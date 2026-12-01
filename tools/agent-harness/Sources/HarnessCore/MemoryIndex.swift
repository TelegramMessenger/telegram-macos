import CryptoKit
import Foundation

public struct Embedder {
    public let model: String
    public let embed: ([String]) -> Result<[[Float]], HarnessFailure>

    public init(model: String, embed: @escaping ([String]) -> Result<[[Float]], HarnessFailure>) {
        self.model = model
        self.embed = embed
    }

    public static func prefixes(model: String) -> (query: String, document: String) {
        let name = model.lowercased()
        if name.contains("qwen3-embedding") {
            return ("Instruct: Given a question about the user, retrieve notes and past conversations that answer it\nQuery: ", "")
        }
        if name.contains("nomic-embed") {
            return ("search_query: ", "search_document: ")
        }
        if name.contains("nemotron") || name.contains("e5-") || name.contains("/e5") {
            return ("query: ", "passage: ")
        }
        return ("", "")
    }

    public static func defaultModel(provider: String) -> String? {
        switch provider {
        case "openrouter": return "nvidia/nemotron-3.5-embed-8b:free"
        case "openai": return "text-embedding-3-small"
        case "ollama": return "nomic-embed-text"
        default: return nil
        }
    }

    public static func openAICompatible(baseURL: String, model: String, headers: [(String, String)], timeout: TimeInterval = 15) -> Embedder {
        return Embedder(model: model) { texts in
            guard let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/embeddings") else {
                return .failure(HarnessFailure("bad embeddings url"))
            }
            var request = URLRequest(url: url, timeoutInterval: timeout)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            for (name, value) in headers {
                request.setValue(value, forHTTPHeaderField: name)
            }
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model, "input": texts])
            var outcome: Result<[[Float]], HarnessFailure> = .failure(HarnessFailure("the embeddings request timed out"))
            let done = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: request) { data, response, error in
                defer { done.signal() }
                if let error {
                    outcome = .failure(HarnessFailure(error.localizedDescription))
                    return
                }
                outcome = Embedder.parse(data ?? Data(), status: (response as? HTTPURLResponse)?.statusCode ?? 0, count: texts.count)
            }.resume()
            _ = done.wait(timeout: .now() + timeout + 5)
            return outcome
        }
    }

    static func parse(_ data: Data, status: Int, count: Int) -> Result<[[Float]], HarnessFailure> {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let error = object?["error"] as? [String: Any] {
            return .failure(HarnessFailure(error["message"] as? String ?? "embeddings failed (\(status))"))
        }
        guard status == 200, let items = object?["data"] as? [[String: Any]] else {
            return .failure(HarnessFailure("embeddings failed (\(status))"))
        }
        let ordered = items.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
        let vectors = ordered.compactMap { item in (item["embedding"] as? [NSNumber])?.map(\.floatValue) }
        guard vectors.count == count, vectors.allSatisfy({ !$0.isEmpty }) else {
            return .failure(HarnessFailure("embeddings returned \(vectors.count) of \(count) vectors"))
        }
        return .success(vectors)
    }
}

public final class MemoryIndex {
    public static let batchSize = 32
    public static let maxPerSearch = 128
    public static var cooldown: TimeInterval = 60

    private struct Stored: Codable {
        var model: String
        var vectors: [String: [Float]]
    }

    private let url: URL?
    private let journal: Journal
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "org.telegram.agent-harness.memory-index", qos: .utility)
    private var stored: Stored
    private var lastFailure: Date?
    private var failureLogged = false
    private var saveScheduled = false
    private let saveQueue = DispatchQueue(label: "org.telegram.agent-harness.memory-index.save", qos: .utility)
    private(set) var writes = 0
    static let saveDelay: TimeInterval = 2
    public var embedder: Embedder? {
        didSet {
            lock.lock()
            if let model = embedder?.model, model != stored.model {
                stored = Stored(model: model, vectors: [:])
            }
            lastFailure = nil
            lock.unlock()
        }
    }

    public init(url: URL?, journal: Journal, embedder: Embedder? = nil) {
        self.url = url
        self.journal = journal
        var value = Stored(model: embedder?.model ?? "", vectors: [:])
        if let url, let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(Stored.self, from: data), decoded.model == value.model || embedder == nil {
            value = decoded
        }
        stored = value
        self.embedder = embedder
    }

    public var isEnabled: Bool {
        return embedder != nil
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return stored.vectors.count
    }

    static func key(_ text: String) -> String {
        return SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func cosine(_ lhs: [Float], _ rhs: [Float]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else {
            return 0
        }
        var dot: Float = 0
        var left: Float = 0
        var right: Float = 0
        for index in lhs.indices {
            dot += lhs[index] * rhs[index]
            left += lhs[index] * lhs[index]
            right += rhs[index] * rhs[index]
        }
        return left > 0 && right > 0 ? Double(dot / (left.squareRoot() * right.squareRoot())) : 0
    }

    private var coolingDown: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lastFailure.map { Date().timeIntervalSince($0) < MemoryIndex.cooldown } ?? false
    }

    private func vectors(_ texts: [String], limit: Int) -> [String: [Float]]? {
        guard let embedder, !coolingDown else {
            return nil
        }
        lock.lock()
        var found: [String: [Float]] = [:]
        var missing: [String] = []
        var seen = Set<String>()
        for text in texts where seen.insert(text).inserted {
            if let vector = stored.vectors[MemoryIndex.key(text)] {
                found[text] = vector
            } else {
                missing.append(text)
            }
        }
        lock.unlock()
        var added = false
        let pending = Array(missing.prefix(limit))
        for start in stride(from: 0, to: pending.count, by: MemoryIndex.batchSize) {
            let chunk = Array(pending[start ..< min(start + MemoryIndex.batchSize, pending.count)])
            switch embedder.embed(chunk) {
            case let .success(vectors):
                lock.lock()
                for (text, vector) in zip(chunk, vectors) {
                    stored.vectors[MemoryIndex.key(text)] = vector
                    found[text] = vector
                }
                failureLogged = false
                lock.unlock()
                added = true
            case let .failure(failure):
                lock.lock()
                lastFailure = Date()
                let log = !failureLogged
                failureLogged = true
                lock.unlock()
                if log {
                    journal.log("memory", "semantic search is off for now, using keywords: \(failure.message)")
                }
                if added {
                    save()
                }
                return found.isEmpty ? nil : found
            }
        }
        if added {
            save()
        }
        return found
    }

    private var prefixes: (query: String, document: String) {
        return Embedder.prefixes(model: embedder?.model ?? "")
    }

    public func similarities(_ query: String, to texts: [String]) -> [Double]? {
        let prefixes = self.prefixes
        let target = prefixes.query + query
        let documents = texts.map { prefixes.document + $0 }
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let found = vectors([target] + documents, limit: MemoryIndex.maxPerSearch), let vector = found[target] else {
            return nil
        }
        return documents.map { text in found[text].map { MemoryIndex.cosine(vector, $0) } ?? 0 }
    }

    public func warm(_ texts: [String]) {
        guard embedder != nil, !texts.isEmpty else {
            return
        }
        let documents = texts.map { prefixes.document + $0 }
        queue.async { [weak self] in
            _ = self?.vectors(documents, limit: 2000)
        }
    }

    public func waitForWarmUp() {
        queue.sync {}
    }

    public func prune(keeping texts: [String]) {
        let prefix = prefixes.document
        let keys = Set(texts.map { MemoryIndex.key(prefix + $0) })
        lock.lock()
        let before = stored.vectors.count
        stored.vectors = stored.vectors.filter { keys.contains($0.key) }
        let changed = stored.vectors.count != before
        lock.unlock()
        if changed {
            save()
        }
    }

    private func save() {
        guard url != nil else {
            return
        }
        lock.lock()
        let scheduled = saveScheduled
        saveScheduled = true
        lock.unlock()
        guard !scheduled else {
            return
        }
        saveQueue.asyncAfter(deadline: .now() + MemoryIndex.saveDelay) { [weak self] in
            self?.writeSnapshot()
        }
    }

    public func flush() {
        saveQueue.sync {
            writeSnapshot()
        }
    }

    private func writeSnapshot() {
        guard let url else {
            return
        }
        lock.lock()
        saveScheduled = false
        let snapshot = stored
        lock.unlock()
        guard let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        lock.lock()
        writes += 1
        lock.unlock()
    }
}
