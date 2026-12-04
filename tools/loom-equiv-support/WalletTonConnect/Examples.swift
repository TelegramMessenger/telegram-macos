import LoomCore
@testable import WalletTonConnectFixture

func walletTonConnectExamples() -> [ScreenExample] {
    requestExamples(preview: false)
}

func walletTonConnectPreviewExamples() -> [ScreenExample] {
    requestExamples(preview: true)
}

private func requestExamples(preview: Bool) -> [ScreenExample] {
    typealias Presentation = WalletTransferPresentation
    typealias Item = Presentation.PreviewItem
    typealias Field = Presentation.SigningField
    var examples: [ScreenExample] = []
    func add(_ name: String, _ session: WalletTonConnectLoomSession) {
        examples.append(ScreenExample(name: name, state: preview ? [:] : initialHeader(session), functions: ["walletTonConnect.state": session.record()],
                                      events: preview ? ["primary": []] : ["primary": [], "close": []],
                                      observedSlots: preview ? [] : ["button", "headerTitle", "headerSubtitle"]))
    }
    let rtl = "\u{05E9}\u{05DC}\u{05D5}\u{05DD}"
    let longName = String(repeating: rtl + " %@ 👩🏽‍💻 ", count: 8)
    let permissions: [[WalletContext.Permission]] = [[], [.address], [.proof("")], [.proof(rtl), .address, .proof("x%y.test"), .proof(rtl)]]
    for (index, list) in permissions.enumerated() {
        for locked in [false, true] {
            let subject = Subject.connection(.init(applicationName: index == 0 ? "" : longName, permissions: list))
            add("connection-\(index)-locked-\(locked)", .init(subject: subject, isSigning: false, inputOpen: !locked, requestingBot: index == 2 ? "" : index == 3 ? longName : nil, iconVersion: index))
        }
    }
    func operation(_ name: String, messages: [WalletContext.Message] = [], items: [Item] = [],
                   signing: Presentation.SigningContent? = nil, validUntil: Int? = nil, fee: String? = nil,
                   rate: Double? = nil, processing: Bool = false) {
        let method: WalletContext.Method
        switch signing {
        case nil: method = .sendTransaction
        case .message: method = .signMessage
        default: method = .signData
        }
        let request = WalletContext.TonConnectOperationRequest(messages: messages, signing: signing, items: items,
                                                               method: method, validUntil: validUntil, feeNanograms: fee)
        add(name, .init(subject: .operation(request), isSigning: signing != nil, inputOpen: true, processing: processing,
                        walletState: .init(fiat: .init(selectedRate: rate.map { .init(unitsPerGram: $0) }))))
    }
    let addresses = ["", "12345678", "123456789", longName, "👩🏽‍💻e\u{301}" + rtl]
    let amounts = ["0", "all", "12345678901234567890123", "?", "1500000000"]
    let messages = zip(addresses, amounts).map { WalletContext.Message(destination: $0, amountNanograms: $1) }
    let kinds: [Item.Kind] = [.transfer, .callContract, .deployContract, .excess, .unknown]
    let directions: [Item.Direction?] = [.outgoing, .incoming, nil]
    var items: [Item] = []
    for kind in kinds {
        for direction in directions {
            for address in [nil, "", longName] as [String?] {
                let i = items.count
                items.append(Item(id: "\(i)", kind: kind, direction: direction, address: address,
                                  amount: i % 4 == 0 ? nil : amounts[i % amounts.count],
                                  comment: [nil, " \n\t", " \(rtl)\n "][i % 3], succeeded: i % 2 == 0))
            }
        }
    }
    operation("empty")
    operation("one", messages: [messages[1]], items: [items[0]], fee: "0", rate: 1)
    operation("many", messages: Array(messages.reversed()), items: items, fee: "100000000", rate: 1.2, processing: true)
    operation("text", signing: .text(longName), fee: "1", rate: 0.01)
    operation("binary", signing: .binary)
    let fields = [Field(name: "", value: "", depth: -1), Field(name: rtl, value: longName, depth: 2),
                  Field(name: "👩🏽‍💻", value: "line\nbreak", depth: 5)]
    operation("cell", signing: .cell(fields))
    operation("empty-cell", signing: .cell([]))
    operation("message", signing: .message([[], fields, [], [fields[0]], []]), validUntil: 1767225600, fee: "1000000000")
    operation("message-no-date", signing: .message([]))
    operation("long-cell", signing: .cell((0..<260).map { Field(name: "key\($0)", value: "\($0)", depth: $0 % 7) }))
    return examples
}
