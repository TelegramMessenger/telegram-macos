import Foundation

public final class DictationMultiLocaleRecognizer: DictationRecognizer, @unchecked Sendable {
    public let kind: DictationEngineKind
    private let relay = DictationUpdateRelay()
    private let lock = NSLock()
    private let children: [DictationRecognizer]
    private let locales: [Locale]
    private let now: @Sendable () -> UInt64
    private var race: DictationLanguageRace
    public var log: ((String) -> Void)?

    public init(kind: DictationEngineKind, candidates: [(locale: Locale, recognizer: DictationRecognizer)], now: @escaping @Sendable () -> UInt64 = DictationClock.now) {
        self.kind = kind
        self.children = candidates.map(\.recognizer)
        self.locales = candidates.map(\.locale)
        self.now = now
        race = DictationLanguageRace(locales: candidates.map { $0.locale.identifier(.bcp47) })
    }

    public var onUpdate: DictationUpdateHandler? {
        get { relay.value }
        set { relay.value = newValue }
    }

    public var detectedLanguage: String? {
        lock.withLock { race.winner.flatMap { race.candidates[$0].text.isEmpty ? nil : race.candidates[$0].language } }
    }

    public var raceState: DictationLanguageRace {
        lock.withLock { race }
    }

    public func prepare(locale: Locale) async throws {
        let tasks = children.indices.map { index -> Task<Error?, Never> in
            let child = children[index]
            let locale = locales[index]
            return Task {
                do {
                    try await child.prepare(locale: locale)
                    return nil
                } catch {
                    return error
                }
            }
        }
        var failures: [Int: Error] = [:]
        for index in tasks.indices {
            if let error = await tasks[index].value {
                failures[index] = error
            }
        }
        guard failures.count < children.count else {
            throw failures.sorted { $0.key < $1.key }.first?.value ?? DictationRecognitionError.unavailable(DictationEnginePlan.appleUnavailable)
        }
        let steps = lock.withLock { failures.keys.sorted().map { race.drop($0) } }
        for step in steps {
            apply(step)
        }
    }

    public func begin() {
        let live = Set(lock.withLock { race.live })
        for index in children.indices where live.contains(index) {
            children[index].onUpdate = { [weak self] update in
                self?.received(update, from: index)
            }
            children[index].begin()
        }
    }

    public func append(_ samples: [Float]) {
        let live = lock.withLock { race.live }
        for index in live {
            children[index].append(samples)
        }
    }

    public func finish() async throws -> String {
        let live = lock.withLock { race.live }
        let tasks = live.map { index -> Task<String, Error> in
            let child = children[index]
            return Task {
                try await child.finish()
            }
        }
        let results = await withTaskCancellationHandler {
            var results: [Int: Result<String, Error>] = [:]
            for (index, task) in zip(live, tasks) {
                results[index] = await task.result
            }
            return results
        } onCancel: {
            tasks.forEach { $0.cancel() }
        }
        let finals = results.compactMapValues { try? $0.get() }
        let decidedBefore = lock.withLock { race.winner != nil }
        let (chosen, update) = lock.withLock { () -> (Int?, DictationTranscriptUpdate?) in
            let chosen = race.settle(finals: finals)
            return (chosen, chosen.map { publication(final: finals[$0]) })
        }
        if !decidedBefore {
            let languages = lock.withLock { race.candidates.map(\.language) }
            let lengths = live.map { "\(languages[$0])=\(finals[$0]?.count ?? -1)" }.joined(separator: " ")
            report(lock.withLock { race }, note: "settled at the end, finals \(lengths)")
        }
        if let update {
            relay.send(update)
        }
        guard let chosen, let result = results[chosen] else {
            log?("dictation language race had no result: chosen \(chosen.map(String.init) ?? "none"), finished \(results.keys.sorted()), winner \(lock.withLock { race.winner }.map(String.init) ?? "none")")
            throw results.values.compactMap { result -> Error? in
                if case .failure(let error) = result {
                    return error
                }
                return nil
            }.first ?? DictationRecognitionError.noSpeech
        }
        return try result.get()
    }

    public func cancel() async {
        let live = lock.withLock { race.live }
        for index in live {
            children[index].onUpdate = nil
            await children[index].cancel()
        }
    }

    private func received(_ update: DictationTranscriptUpdate, from index: Int) {
        let (step, publication) = lock.withLock { () -> (DictationLanguageRace.Step, DictationTranscriptUpdate?) in
            let step = race.update(index, committed: update.committed, volatile: update.volatile, confidence: update.confidence, at: now())
            return (step, step.publish ? self.publication(final: nil) : nil)
        }
        cancelLosers(step.losers)
        if step.decided != nil {
            report(lock.withLock { race })
        }
        if let publication {
            relay.send(publication)
        }
    }

    private func report(_ race: DictationLanguageRace, note: String = "decided from updates") {
        guard let log, let winner = race.winner else { return }
        let rows = race.candidates.map { candidate in
            "\(candidate.language) score=\(String(format: "%.2f", candidate.score)) stability=\(String(format: "%.2f", candidate.stability.value)) confidence=\(candidate.confidence.map { String(format: "%.2f", $0) } ?? "nil") plausibility=\(candidate.plausibility.map { String(format: "%.2f", $0) } ?? "nil") chars=\(candidate.text.count)\(candidate.dropped ? " dropped" : "")"
        }
        log("dictation language race → \(race.candidates[winner].language) (\(note)): \(rows.joined(separator: "; "))")
    }

    private func apply(_ step: DictationLanguageRace.Step) {
        cancelLosers(step.losers)
    }

    private func cancelLosers(_ losers: [Int]) {
        for index in losers {
            let child = children[index]
            child.onUpdate = nil
            Task.detached {
                await child.cancel()
            }
        }
    }

    private func publication(final: String?) -> DictationTranscriptUpdate {
        guard let candidate = race.current else {
            return DictationTranscriptUpdate(decided: false)
        }
        let decided = race.winner != nil
        if let final, decided {
            return DictationTranscriptUpdate(committed: final, volatile: "", confidence: candidate.confidence, language: candidate.language, decided: true)
        }
        if decided {
            return DictationTranscriptUpdate(committed: candidate.committed, volatile: candidate.volatile, confidence: candidate.confidence, language: candidate.language, decided: true)
        }
        return DictationTranscriptUpdate(committed: "", volatile: candidate.text, confidence: candidate.confidence, language: candidate.language, decided: false)
    }
}
