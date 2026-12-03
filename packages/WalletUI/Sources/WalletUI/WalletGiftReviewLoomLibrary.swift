import Cocoa
import ColorPalette
import InputDataUI
import Localization
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

let walletGiftReviewGramKey = "walletGiftReview:gram"

func walletGiftReviewHex(_ color: NSColor) -> String {
    guard let color = color.usingColorSpace(.sRGB) else { return "accent" }
    func component(_ value: CGFloat) -> Int { Int(round(min(max(value, 0), 1) * 255)) }
    return String(format: "#%02x%02x%02x%02x", component(color.redComponent), component(color.greenComponent), component(color.blueComponent), component(color.alphaComponent))
}

func walletGiftReviewLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    return base.derived {
        var context = base.refresh()
        context.theme.colors["giftReviewGray"] = theme.colors.darkGrayText.cgColor
        let fallback = context.theme.images
        let gram = NSImage(named: "Wallet_TransactionGram")?.precomposed()
        context.theme.images = { name in
            name == walletGiftReviewGramKey ? gram : fallback?(name)
        }
        return context
    }
}

@available(macOS 10.15, *)
func walletGiftReviewTable(_ rows: [WalletGiftReviewRow], width: CGFloat) -> Value {
    let labelFont = NSFont.normal(.text)
    func attributed(_ row: WalletGiftReviewRow) -> NSAttributedString {
        if row.isAddress {
            return walletAddressGrid(row.value, font: .code(.text), columnCount: 3)
        }
        let text = NSMutableAttributedString()
        text.append(string: row.value, color: .black, font: labelFont)
        if let detail = row.detail {
            text.append(string: detail, color: .black, font: labelFont)
        }
        return text
    }
    let labels = rows.map { WalletDetailsLoomLibrary.measure(.initialize(string: $0.label, color: .black, font: labelFont), width: width / 1.5 - 40).size }
    let column = (labels.map(\.width).max() ?? 0) + 20
    let valueWidth = width - 40 - column - 20
    var records: [Value] = []
    var spoken: [String] = []
    for (index, (row, label)) in zip(rows, labels).enumerated() {
        let badgeWidth = row.badge.map { WalletDetailsLoomLibrary.measure(.initialize(string: $0.title, color: .black, font: .normal(.small)), width: .greatestFiniteMagnitude).size.width + 16 } ?? 0
        let valueMax = max(1, valueWidth - (row.gram ? 25 : 0) - badgeWidth)
        let value = WalletDetailsLoomLibrary.measure(attributed(row), width: valueMax).size
        var spans: [Value]
        if row.isAddress {
            spans = walletGiftReviewSpans(attributed(row))
        } else {
            spans = [.record(["text": .string(row.value), "color": .string("text")])]
            if let detail = row.detail, !detail.isEmpty {
                spans.append(.record(["text": .string(detail), "color": .string("secondary")]))
            }
        }
        let badgeColor = row.badge.map { $0.color.map(walletGiftReviewHex) ?? "accent" } ?? "accent"
        records.append(.record([
            "id": .string(String(index)),
            "label": .string(row.label),
            "labelMax": .double(Double(max(1, width / 1.5 - 40))),
            "spans": .list(spans),
            "valueMax": .double(Double(valueMax)),
            "icon": .string(row.gram ? walletGiftReviewGramKey : ""),
            "badge": .string(row.badge?.title ?? ""),
            "badgeColor": .string(badgeColor),
            "height": .double(Double(label.height + 8 + value.height)),
        ]))
        let spokenValue = row.spokenValue ?? row.value + (row.detail ?? "")
        let parts = [spokenValue, row.badge?.title ?? ""].filter { !$0.isEmpty }
        if row.label.isEmpty {
            if !parts.isEmpty { spoken.append(parts.joined(separator: ", ")) }
        } else {
            spoken.append(parts.isEmpty ? row.label : "\(row.label): " + parts.joined(separator: ", "))
        }
    }
    return .record([
        "column": .double(Double(column)),
        "rows": .list(records),
        "spoken": .string(spoken.joined(separator: ", ")),
    ])
}

func walletGiftReviewSpans(_ note: NSAttributedString) -> [Value] {
    var spans: [Value] = []
    note.enumerateAttributes(in: NSRange(location: 0, length: note.length)) { attributes, range, _ in
        let text = note.attributedSubstring(from: range).string
        guard !text.isEmpty else { return }
        let font = attributes[.font] as? NSFont ?? .normal(.text)
        let color = attributes[.foregroundColor] as? NSColor ?? theme.colors.text
        var record: [String: Value] = ["text": .string(text), "size": .double(Double(font.pointSize)), "color": .string(walletGiftReviewHex(color))]
        if font.fontDescriptor.symbolicTraits.contains(.monoSpace) {
            record["mono"] = .bool(true)
            record["weight"] = .string("medium")
        }
        spans.append(.record(record))
    }
    return spans
}

final class WalletGiftReviewSession {
    weak var modal: LoomModalController?
    var confirmed = false
}

@available(macOS 10.15, *)
func walletGiftReviewState(_ review: WalletGiftReview, compact: Bool, width: CGFloat) -> [String: Value] {
    var state: [String: Value] = [
        "compact": .bool(compact),
        "summary": .string(review.summary),
        "infoCentering": .string(compact ? "round" : "floor"),
        "bottomInset": .double(compact ? 20 : 0),
        "ok": .string(review.confirmationTitle),
        "cancel": .string(L.modal.cancel),
        "glassAppearance": .string(theme.colors.isDark ? "dark" : "light"),
    ]
    if !review.rows.isEmpty {
        state["table"] = walletGiftReviewTable(review.rows, width: width)
    }
    if let note = review.note {
        let inset: Double = review.showsCloseButton && !compact ? 7.5 : 5
        state["note"] = .record(["spans": .list(walletGiftReviewSpans(note)), "top": .double(inset), "bottom": .double(inset)])
    }
    return state
}
