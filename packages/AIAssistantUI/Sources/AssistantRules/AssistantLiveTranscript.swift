public final class AssistantLiveTranscript {
    public final class Chunks<Chunk> {
        private var deferred: [Chunk] = []
        private var release: (() -> Void)?

        public init() {}

        deinit { release?() }

        public func add(_ chunk: Chunk, process: (Chunk) -> Bool) {
            if !deferred.isEmpty || !process(chunk) { deferred.append(chunk) }
        }

        public func resume(process: (Chunk) -> Bool) {
            let items = deferred
            deferred = []
            for (index, item) in items.enumerated() where !process(item) {
                deferred = Array(items[index...])
                return
            }
            release?()
            release = nil
        }

        public func finish(process: (Chunk) -> Bool, release: @escaping () -> Void) {
            self.release = release
            resume(process: process)
        }
    }

    public struct Line {
        public let id: Int32?
        let speaker: String
        public let text: String
        let end: Double
    }

    private static let contextLimit = 12000
    private static let mergeGap: Double = 20
    private static let lineLimit = 1200

    public var card: AIAssistantLiveWidget.Card
    private var parts: [AssistantCallTranscript.Part] = []
    private var speakers = Set<String>()
    private var line: (id: Int32, speaker: String, text: String, end: Double)?

    public init(_ card: AIAssistantLiveWidget.Card) {
        self.card = card
    }

    public func keep(_ text: String, speaker: String, start: Double) {
        parts.append((start, speaker, text))
        speakers.insert(speaker)
    }

    public func next(_ text: String, speaker: String, start: Double, end: Double) -> Line {
        guard let line, line.speaker == speaker, start - line.end < Self.mergeGap, line.text.count + text.count < Self.lineLimit else {
            return Line(id: nil, speaker: speaker, text: text, end: end)
        }
        return Line(id: line.id, speaker: speaker, text: line.text + " " + text, end: end)
    }

    public func shown(_ next: Line, id: Int32) {
        line = (id, next.speaker, next.text, next.end)
        if next.id == nil {
            card.lines += 1
        }
        card.speakers = speakers.count
    }

    public func startNewLine() {
        line = nil
    }

    public var context: String {
        let transcript = AssistantCallTranscript.text(parts)
        return transcript.count > Self.contextLimit ? "…\n" + String(transcript.suffix(Self.contextLimit)) : transcript
    }

    public var endedContext: String {
        return String(AssistantCallTranscript.text(parts).suffix(Self.contextLimit))
    }
}
