import Foundation

public struct AIAssistantHistoryProbe: Equatable {
    public let blank: Bool
    public let empty: Bool
    public let attention: Bool

    public init(blank: Bool, empty: Bool, attention: Bool) {
        self.blank = blank
        self.empty = empty
        self.attention = attention
    }
}

extension AIAssistantHistory {
    public static func probe(directory: URL, attention: (([AIAssistantRecord]) -> Bool)? = nil) -> AIAssistantHistoryProbe? {
        let file = directory.appendingPathComponent("history.json")
        AIAssistantHistorySaver.flushIfRegistered(file)
        let hasDraft = FileManager.default.fileExists(atPath: directory.appendingPathComponent("composer.json").path)
        let keptAside = !AIAssistantDamagedFile.copies(of: file).isEmpty
        guard FileManager.default.fileExists(atPath: file.path) else {
            return AIAssistantHistoryProbe(blank: !keptAside && !hasDraft, empty: !hasDraft, attention: false)
        }
        guard let data = try? AIAssistantEncryptedStorage.read(from: file), !data.isEmpty, let stored = try? JSONDecoder().decode(AIAssistantLossyArray<AIAssistantRecord>.self, from: data), stored.dropped == 0 else {
            return nil
        }
        var records = stored.elements
        let blank = !hasDraft && !keptAside && !records.contains { $0.outgoing || $0.speaker != nil }
        var needsAttention = records.contains { $0.delivery != nil }
        if let attention {
            var pages = AIAssistantWidgetPages(directory: directory)
            records = records.map { pages.expanded($0) }
            needsAttention = needsAttention || attention(records)
        }
        return AIAssistantHistoryProbe(blank: blank, empty: !hasDraft && records.isEmpty, attention: needsAttention)
    }

    public static func probe(_ directories: [Int32: URL], attention: [Int32: ([AIAssistantRecord]) -> Bool], on queue: DispatchQueue, completion: @escaping ([Int32: AIAssistantHistoryProbe]) -> Void) {
        queue.async {
            var results: [Int32: AIAssistantHistoryProbe] = [:]
            for (id, directory) in directories {
                if let probe = AIAssistantHistory.probe(directory: directory, attention: attention[id]) {
                    results[id] = probe
                }
            }
            completion(results)
        }
    }
}

extension AIAssistantHistorySaver {
    static func flushIfRegistered(_ file: URL) {
        registered(file)?.flush()
    }
}
