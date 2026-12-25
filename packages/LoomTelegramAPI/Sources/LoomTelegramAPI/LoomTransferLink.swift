import Foundation

public struct LoomTransferLink {
    public let address: String
    public let amount: Int64?
    public let comment: String?

    public init(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.prefix(4).lowercased() == "ton:" else {
            (address, amount, comment) = (text, nil, nil)
            return
        }
        guard let url = URLComponents(string: text),
              url.queryItems?.contains(where: { ["bin", "init", "jetton"].contains($0.name.lowercased()) && $0.value?.isEmpty == false }) != true else {
            (address, amount, comment) = ("", nil, nil)
            return
        }
        if url.host?.lowercased() == "transfer" {
            address = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            address = url.host.flatMap { $0.isEmpty ? nil : $0 } ?? text
        }
        func field(_ name: String) -> String? { url.queryItems?.first { $0.name == name }?.value }
        amount = field("amount").flatMap(Int64.init).flatMap { $0 > 0 ? $0 : nil }
        comment = field("text").flatMap { $0.isEmpty ? nil : $0 }
    }
}

public struct LoomTransferOrder {
    public enum Funding { case ready, insufficient, changed }
    public let address: String
    public let amount: Int64
    public let sendAll: Bool
    public let comment: String?
    public let encrypted: Bool
    public let estimatedFee: Int64?

    public init(address: String, amount: Int64, sendAll: Bool, comment: String?, encrypted: Bool, estimatedFee: Int64?) {
        self.address = address
        self.amount = amount
        self.sendAll = sendAll
        self.comment = comment
        self.encrypted = encrypted && comment != nil
        self.estimatedFee = estimatedFee
    }

    public func funding(balance: Int64?) -> Funding {
        guard let balance, amount <= balance else { return .insufficient }
        return sendAll && amount != balance ? .changed : .ready
    }
}

public enum LoomTransferEvent: Equatable {
    case submitted
    case uncertain
    case released
    case confirmed
    case walletChanged
}

public struct LoomTransferProgress {
    public enum Receipt { case missing, pending, failed, confirmed, walletChanged }

    private var seen: Bool
    private var reported = false
    public private(set) var finishedObserving = false
    public private(set) var released = false
    public var finished: Bool { finishedObserving && released }

    public init(registered: Bool) { seen = registered }

    public mutating func receipt(_ value: Receipt) -> LoomTransferEvent? {
        guard !finishedObserving else { return nil }
        switch value {
        case .pending: seen = true
        case .missing: finishedObserving = seen
        case .failed: finishedObserving = true
        case .confirmed:
            finishedObserving = true
            return .confirmed
        case .walletChanged:
            finishedObserving = true
            return .walletChanged
        }
        return nil
    }

    public mutating func submitted(uncertain: Bool) -> [LoomTransferEvent] {
        guard !released else { return [] }
        var events: [LoomTransferEvent] = reported ? [] : [.submitted]
        reported = true
        if uncertain && !finishedObserving { events.append(.uncertain) }
        return events
    }

    public mutating func release() -> LoomTransferEvent? {
        guard !released else { return nil }
        released = true
        return .released
    }
}
