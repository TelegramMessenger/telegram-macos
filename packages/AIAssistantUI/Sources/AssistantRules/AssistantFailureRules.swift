public protocol AssistantFailure: Equatable {
    var canContinue: Bool { get }
}

public protocol AssistantFailureRecord {
    associatedtype Failure: AssistantFailure
    var id: Int32 { get }
    var outgoing: Bool { get }
    var failure: Failure? { get }
}

public enum AssistantFailureAction {
    case resume
    case retry
}

public enum AssistantRetryCommand: Equatable {
    case run(Int32, AssistantFailureAction)
    case ignore
    case pass
}

public struct AssistantFailureFacts<Failure: AssistantFailure>: Equatable {
    public var failure: Failure
    public var canRetry: Bool
    public var spent: Bool
    public var running: Bool

    public init(failure: Failure, canRetry: Bool, spent: Bool, running: Bool) {
        self.failure = failure
        self.canRetry = canRetry
        self.spent = spent
        self.running = running
    }
}

public protocol AssistantFailureRules {}

extension AssistantFailureRules {
    public static func action<Failure>(_ facts: AssistantFailureFacts<Failure>) -> AssistantFailureAction? {
        facts.failure.canContinue ? .resume : facts.canRetry ? .retry : nil
    }

    public static func keepsRetry<Record: AssistantFailureRecord>(_ record: Record) -> Bool {
        record.failure?.canContinue == false
    }

    public static func live<Record: AssistantFailureRecord>(in records: [Record], before id: Int32? = nil) -> Record? {
        let end = id.flatMap { id in records.firstIndex { $0.id == id } } ?? records.endIndex
        for record in records[..<end].reversed() {
            if record.failure != nil { return record }
            if record.outgoing { return nil }
        }
        return nil
    }

    public static func followed<Record: AssistantFailureRecord>(_ id: Int32, in records: [Record]) -> Bool {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return false }
        return records[(index + 1)...].contains { $0.outgoing }
    }

    public static func retryCommand<Record: AssistantFailureRecord>(_ records: [Record], before id: Int32? = nil, canRetry: (Int32) -> Bool, ran: (Int32) -> Bool) -> AssistantRetryCommand {
        guard let card = live(in: records, before: id), let failure = card.failure else { return .pass }
        if ran(card.id) { return .ignore }
        if failure.canContinue { return .run(card.id, .resume) }
        return canRetry(card.id) ? .run(card.id, .retry) : .pass
    }
}
