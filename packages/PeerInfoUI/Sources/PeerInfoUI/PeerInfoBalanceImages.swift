struct PeerInfoBalancePart: Equatable {
    enum Currency: String { case stars, ton, filledTon }

    let currency: Currency
    let text: String

    static func managed(ton: String?, stars: String?) -> [Self] {
        [ton.map { Self(currency: .filledTon, text: $0) }, stars.map { Self(currency: .stars, text: $0) }].compactMap { $0 }
    }
}
