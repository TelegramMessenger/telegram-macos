package func qrStudioNormalizedEmoji(_ emoji: String, removingSkinTone: Bool = false) -> String {
    String(String.UnicodeScalarView(emoji.unicodeScalars.filter {
        $0.value != 0xFE0F && $0.value != 0xFE0E && (!removingSkinTone || !(0x1F3FB ... 0x1F3FF).contains($0.value))
    }))
}

package func qrStudioEmoji<T>(_ emoji: String, in pack: [String: T]) -> T? {
    pack[qrStudioNormalizedEmoji(emoji)] ?? pack[qrStudioNormalizedEmoji(emoji, removingSkinTone: true)]
}

package func qrStudioFrameStep(frameDuration: Double) -> Int { frameDuration > 0.0 ? max(1, Int((1.0 / frameDuration / 30.0).rounded())) : 1 }
