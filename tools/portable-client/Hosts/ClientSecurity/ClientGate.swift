public final class ClientGate<Question> {
    public enum Owner { case account, lock }

    public private(set) var isLocked = false
    private var questions: [(question: Question, done: (String) -> Void)] = []

    public init() {}

    public var question: Question? { questions.first?.question }

    public func ask(_ question: Question, by owner: Owner, _ done: @escaping (String) -> Void) {
        guard !isLocked || owner == .lock else { return done("cancel") }
        questions.append((question, done))
    }

    public func next() -> ((String) -> Void)? { questions.isEmpty ? nil : questions.removeFirst().done }

    public func clear() { if !isLocked { questions = [] } }

    public func set(locked: Bool) {
        isLocked = locked
        let dismissed = questions
        questions = []
        dismissed.forEach { $0.done("cancel") }
    }
}
