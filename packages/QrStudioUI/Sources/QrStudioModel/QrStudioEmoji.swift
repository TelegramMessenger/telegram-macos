package func qrStudioNormalizedEmoji(_ emoji: String, removingSkinTone: Bool = false) -> String {
    String(String.UnicodeScalarView(emoji.unicodeScalars.filter {
        $0.value != 0xFE0F && $0.value != 0xFE0E && (!removingSkinTone || !(0x1F3FB ... 0x1F3FF).contains($0.value))
    }))
}

package struct QrStudioEmojiNames {
    private let names: [String: String]

    package init<Names: Sequence>(_ names: Names) where Names.Element == String {
        self.names = Dictionary(names.map { (qrStudioNormalizedEmoji($0), $0) }, uniquingKeysWith: { _, latest in latest })
    }

    package subscript(emoji: String) -> String? {
        self.names[qrStudioNormalizedEmoji(emoji)] ?? self.names[qrStudioNormalizedEmoji(emoji, removingSkinTone: true)]
    }
}

package struct QrStudioEmojiSelection: Equatable {
    package private(set) var fileIds: [Int64: Int] = [:]
    package private(set) var unicode: [String: Int] = [:]

    package init(_ items: [(id: Int64, unicode: String?)]) {
        for (index, item) in items.enumerated() {
            guard let value = item.unicode else {
                self.fileIds[item.id] = index + 1
                continue
            }
            let stripped = String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value != 0xFE0F }))
            for variant in [value, stripped, stripped + "\u{FE0F}"] where self.unicode[variant] == nil { self.unicode[variant] = index + 1 }
        }
    }
}
