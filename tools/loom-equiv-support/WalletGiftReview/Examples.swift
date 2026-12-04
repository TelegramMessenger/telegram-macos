import WalletGiftReviewFixture

func walletGiftReviewExamples() -> [ScreenExample] {
    [true, false].flatMap { compact in
        ["", "Review **gift**"].enumerated().map { index, summary in
            ScreenExample(name: "compact-\(compact)-summary-\(index)",
                          state: giftReviewState(compact: compact, summary: summary, ok: "Transfer"),
                          events: ["primary": [], "secondary": [], "cancel": []])
        }
    }
}
