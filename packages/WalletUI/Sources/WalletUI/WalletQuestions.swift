import LoomCore

final class WalletQuestions {
    typealias Answer = (_ accepted: Bool, _ choice: Value) -> Void

    private let send: (_ arguments: [Value]) -> Bool
    private var pending: (id: Int, answer: Answer)?
    private var lastId = 0
    private var isClosed = false

    init(send: @escaping (_ arguments: [Value]) -> Bool) {
        self.send = send
    }

    func ask(_ name: String, _ details: Value = .record([:]), answer: @escaping Answer) {
        refuse()
        lastId += 1
        let id = lastId
        pending = (id, answer)
        if isClosed || !send([.int(id), .string(name), details]) {
            reply(id, accepted: false, choice: .null)
        }
    }

    func reply(_ id: Int, accepted: Bool, choice: Value) {
        guard let pending, pending.id == id else { return }
        self.pending = nil
        pending.answer(accepted, choice)
    }

    func refuse() {
        guard let pending else { return }
        reply(pending.id, accepted: false, choice: .null)
    }

    func close() {
        isClosed = true
        refuse()
    }
}
