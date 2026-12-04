import AppKit
import LoomCore
import LoomUI

enum QrStudioClock {
    static let now = 100.0
}

extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    static func medium(_ size: CGFloat) -> NSFont { systemFont(ofSize: size, weight: .medium) }
    static func digits(_ size: CGFloat, weight: NSFont.Weight) -> NSFont { monospacedDigitSystemFont(ofSize: size, weight: weight) }
}

func floorToScreenPixels(_ value: CGFloat) -> CGFloat {
    floor(value * 2) / 2
}

final class FixtureHostText {
    private var generation: UInt64 = 0

    func register(_ id: String, _ layout: LoomHostTextLayout) -> UInt64 {
        generation += 1
        return generation
    }

    func unregister(_ id: String) {}
}

struct QrStudioColor {
    let nsColor: NSColor

    init(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) {
        nsColor = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

struct FixtureTheme {
    let id: String
}

func qrStudioHex(_ color: String) -> String { color }

enum StudioEvent {
    case failure, emoji, link, image
    case code(QrStudioCodeAction, wasFree: Bool = false)
}

final class StudioFixture {
    var paidPrice: Int64?
    var codeState = QrStudioCodeState()
    var toast: ToastBanner?
    var toastSerial = 0
    var toastDismissItem: DispatchWorkItem?
    let hostText = FixtureHostText()
    let scale: CGFloat = 2
    let pillIsLight = false
    let pillBump = 0
    var pillLastKind = -1
    var pillLastIsLight = false
    var pillSpanCache: [String: (NSAttributedString, Value)] = [:]

    func show(_ event: StudioEvent) {
        switch event {
        case .failure: presentNoPaidTokenError()
        case .emoji: presentPremiumEmojiToast()
        case .link: linkCopied()
        case .image: imageCopied()
        case let .code(action, wasFree): codeToast(action, wasFree: wasFree)
        }
    }

    func state(username: String?, hasGift: Bool, ready: Bool, canEdit: Bool, temporary: Bool, loaded: Bool) -> Value {
        let theme = themeRecord(FixtureTheme(id: "🌙"), ring: "#123456", isSelected: false)
        let palette = paletteRecord("b:1", ring: "#112233", isSelected: true)
        let gifts: [Value] = hasGift ? [.record(["id": "1", "label": "Gift", "selected": false])] : []
        var fields = presentation(username: username, themeRows: [.list([theme])], paletteRows: [.list([palette])],
                                  giftRows: hasGift ? [.list(gifts)] : [], loaded: loaded, giftCount: gifts.count)
        fields["ready"] = .bool(ready)
        fields["canEdit"] = .bool(canEdit)
        fields["temporary"] = .bool(temporary)
        fields["username"] = .string(username ?? "")
        fields["cardHeight"] = 319
        fields["cardRestY"] = 180
        fields["cardOpenY"] = 40
        fields["cardOpenScale"] = .double(0.84)
        fields["pillRestY"] = 515
        fields["pillOpenY"] = 360
        fields["sheetHeight"] = 290
        return .record(fields)
    }
}
