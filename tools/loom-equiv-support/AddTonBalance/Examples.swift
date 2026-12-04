import AddTonBalanceFixture
import LoomCore

func addTonBalanceExamples() -> [ScreenExample] {
    let amounts: [(String, Value?)] = [
        ("default amount", nil),
        ("absent amount", .null),
        ("unknown amount", "unknown"),
        ("blank amount", ""),
        ("invalid numeric string", " 1000000000"),
        ("one nanoton", 1),
        ("below one hundredth", 9_999_999),
        ("one hundredth", 10_000_000),
        ("one significant fractional digit", 109_999_999),
        ("one TON", 1_000_000_000),
        ("just below grouping", 999_999_999_999),
        ("first grouping", 1_000_000_000_000),
        ("two fractional digits", 1_234_567_890_123),
        ("negative amount below display precision", -1),
        ("negative fractional amount", -1_234_567_890_123),
        ("integer largest", .int(Int.max)),
        ("integer smallest", .int(Int.min)),
        ("large amount just below one TON boundary", 9_223_372_035_999_999_999),
        ("signed numeric string with leading zeros", "+0000000000000000000000000000000000000001000000000"),
        ("fractional numeric value", 1_239_999_999.75),
        ("out of range numeric value", 9.2e18),
        ("boolean amount", true),
    ]
    return amounts.flatMap { name, amount in
        [false, true].map { submitted in
            var state: [String: Value] = ["submitted": .bool(submitted)]
            state["tonAmount"] = amount
            return ScreenExample(
                name: name + (submitted ? " after submitting" : ""),
                state: state,
                events: ["primary": []],
                presentationFunctions: ["tonFunding.amount", "format.currency"],
                observedSlots: ["submitted", "tonAmount"],
                makeLibrary: { _ in tonFundingFixture() }
            )
        }
    }
}
