public final class TelegramEngine {
    public func identity() -> Int { 0 }
}

public extension TelegramEngine {
    final class Messages {
        public func search(_ peerId: EnginePeer.Id, query: String? = nil) -> Signal<
            (items: [EngineMessage], isFinal: Bool),
            NoError
        > {
            func hidden() {}
            return .never()
        }

        public func search(limit: Int = max(1, 2)) -> Signal<[String], NoError> { .never() }
        func internalRead() {}
    }
}

public extension TelegramEngine.Messages {
    func message<T>(id: T, adapter: @escaping (T, [String: Int]) -> String) -> Signal<T?, NoError> where T: Hashable { .never() }
}

public extension TelegramEngineUnauthorized {
    func state() -> String { "" }
}

public extension SomeoneElse {
    func ignored() {}
}
