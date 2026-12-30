import Foundation
import TelegramRust

struct QrStudioSprites {
    private var entries = [TelegramQrEntry](repeating: TelegramQrEntry(), count: 512)

    var head: TelegramQrHead { self.entries[0].head }
    var sprites: LazyMapSequence<ArraySlice<TelegramQrEntry>, TelegramQrSprite> {
        self.entries.dropFirst().prefix(Int(self.head.count)).lazy.map(\.sprite)
    }

    mutating func fill(_ ask: (inout [TelegramQrEntry], Int) -> UInt32) -> Bool {
        guard ask(&self.entries, self.entries.count * TelegramQrEntrySize) == TELEGRAM_RUST_DONE else { return false }
        let needed = Int(self.head.count) + 1
        guard needed > self.entries.count else { return true }
        self.entries = [TelegramQrEntry](repeating: TelegramQrEntry(), count: needed)
        return ask(&self.entries, needed * TelegramQrEntrySize) == TELEGRAM_RUST_DONE
    }
}

final class QrStudioPage {
    static let pointerEvents: UInt64 = 1 << 5 | 1 << 9

    private let id = telegram_qr_page_open(0, "", 0).object ?? 0
    private var pointer = (point: CGPoint.zero, bounds: CGSize.zero)
    private var drags: [Double] = []
    private var pattern = QrStudioSprites()
    private(set) var isActive = false
    private(set) var mesh = CGRect.zero

    deinit { _ = loom_bridge_free(self.id) }

    func drag(dx: Double, dy: Double, ended: Bool, at time: Double) {
        self.drags += [dx, dy, ended ? 1.0 : 0.0, time]
        self.isActive = true
    }

    func point(at point: CGPoint?, in size: CGSize) {
        self.pointer = point.map { ($0, size) } ?? (.zero, .zero)
    }

    @discardableResult
    func frame(at time: Double, in size: CGSize) -> CGRect {
        let (point, bounds) = self.pointer
        let numbers: [Double] = [time, size.width, size.height, point.x, point.y, bounds.width, bounds.height] + self.drags
        var answer = [0.0, 0.0, 0.0, 0.0, 0.0]
        self.drags.removeAll()
        _ = telegram_qr_page_frame(self.id, numbers, numbers.count * 8, &answer, 40)
        self.isActive = answer[0] != 0.0
        self.mesh = CGRect(x: answer[1], y: answer[2], width: answer[3], height: answer[4])
        return self.mesh
    }

    func sprites(size: CGSize, revealCenter: CGPoint, time: Double, bornAt: Double, shownAt: Double? = nil, sets: [(at: Double, files: [Int64])] = []) -> LazyMapSequence<ArraySlice<TelegramQrEntry>, TelegramQrSprite>? {
        let view: [Double] = [size.width, size.height, revealCenter.x, revealCenter.y, time, bornAt, shownAt ?? .nan]
        let words = view.map(\.bitPattern) + sets.flatMap { set in [set.at.bitPattern, UInt64(set.files.count)] + set.files.map(UInt64.init(bitPattern:)) }
        return self.pattern.fill { telegram_qr_page_pattern(self.id, words, words.count * 8, &$0, $1) } ? self.pattern.sprites : nil
    }

    static func card(on screen: CGSize, showsUsername: Bool) -> CGRect {
        let numbers: [Double] = [screen.width, screen.height]
        var card = [0.0, 0.0, 0.0, 0.0]
        _ = telegram_qr_card(showsUsername ? 1 : 0, numbers, 16, &card, 32)
        return CGRect(x: card[0], y: card[1], width: card[2], height: card[3])
    }
}

struct QrStudioExport {
    private var pattern = QrStudioSprites()
    var card: TelegramQrHead { self.pattern.head }
    var sprites: LazyMapSequence<ArraySlice<TelegramQrEntry>, TelegramQrSprite> { self.pattern.sprites }

    init?(_ scene: QrStudioExportScene, on canvas: CGSize) {
        let (screen, card) = (scene.screenSize, scene.screenCard)
        var pattern: (kind: UInt64, files: Int) = (0, 0)
        if case let .emoji(_, stickers) = scene.background { pattern = (2, stickers.count) } else if case .gift = scene.background { pattern = (1, 0) }
        var export = TelegramQrExport(
            canvas_width: canvas.width, canvas_height: canvas.height, screen_width: screen.width, screen_height: screen.height,
            x: card.minX, y: card.minY, width: card.width, height: card.height, pattern: pattern.kind, files: UInt64(pattern.files)
        )
        guard self.pattern.fill({ telegram_qr_export(0, &export, TelegramQrExportSize, &$0, $1) }) else { return nil }
    }
}
