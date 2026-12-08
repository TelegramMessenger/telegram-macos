import LoomCore
@testable import MediaPaidPriceFixture

func mediaPaidPriceExamples() -> [ScreenExample] {
    func example(_ name: String, maximum: Any? = nil, amount: String = "", edit: String = "",
                 resolved: Bool = false, hasContext: Bool = true) -> ScreenExample {
        let context = hasContext ? PaidPriceAccount(maximum: maximum) : nil
        return ScreenExample(
            name: name,
            state: ["amount": .string(amount), "resolved": .bool(resolved)],
            events: [
                "input": ["amount", .string(edit)],
                "submit": ["amount"],
                "primary": [],
                "key": ["return"],
                "link": ["https://telegram.org/blog/telegram-stars"],
                "closeButton": [],
            ],
            observedSlots: ["amount", "resolved"],
            makeLibrary: { log in
                let paidPrice = MediaPaidPriceLoomLibrary.make(context: context ?? PaidPriceAccount(maximum: nil)) {
                    log.effect("cancelled", [])
                }
                return LoomLibraries.standard.merged(with: paidPrice)
            }
        )
    }

    return [
        example("empty"),
        example("one", maximum: 1.0, amount: "1", edit: "2"),
        example("configured-limit", maximum: 500.0, amount: "500", edit: "501"),
        example("configured-over-limit", maximum: 500.0, amount: "501", edit: "500"),
        example("missing-configuration", amount: "10000", edit: "10001"),
        example("unavailable-context", amount: "1", edit: "1", hasContext: false),
        example("non-numeric-configuration", maximum: "7", amount: "10000", edit: "10001"),
        example("zero-limit", maximum: 0.0, amount: "0", edit: "1"),
        example("negative-limit", maximum: -5.75, amount: "1", edit: "0"),
        example("fractional-limit", maximum: 2222.75, amount: "2222", edit: "2,223 stars"),
        example("largest-limit", maximum: Double(Int32.max), amount: "2147483647", edit: "2147483648"),
        example("leading-zeros", amount: "00042", edit: "000a42"),
        example("long-input", edit: String(repeating: "9", count: 150) + " stars"),
        example("right-to-left-input", amount: "\u{661}\u{662}\u{663}", edit: "\u{646}\u{62C}\u{648}\u{645} 12\u{663}"),
        example("already-resolved", amount: "42", edit: "9", resolved: true),
    ]
}
