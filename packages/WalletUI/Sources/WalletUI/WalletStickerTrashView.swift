import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import Localization
import InputDataUI
import LoomCore
import LoomUI

@available(macOS 10.15, *)
enum WalletStickerChrome {
    static func makeLoom(id: String, context: any AccountContextProtocol, hostText: LoomHostText, images: LoomImageSource? = nil) -> LoomView? {
        guard let document = try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument(),
              let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return nil
        }
        let loom = LoomView(document: document, context: environment.refreshTheme(), frame: .zero, images: images, trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: hostText)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.clipsToBounds = false
        return loom
    }

    static func smoothsText(in window: NSWindow?) -> Bool {
        return (window?.backingScaleFactor ?? 2) == 1
    }
}

@available(macOS 10.15, *)
final class WalletStickerTrashView: NSView {
    static let height: CGFloat = 48
    static let reach: CGFloat = 90
    private static var font: NSFont { .semibold(15) }
    private static let iconInset: CGFloat = 16
    private static let iconSide: CGFloat = 24
    private static let textGap: CGFloat = 6

    private let hostText: LoomHostText
    private let images: LoomImagePipeline
    private let loom: LoomView?
    private(set) var isHot = false
    private(set) var anchor: NSPoint = .zero
    private var isShown = false
    private var textSize: CGSize = .zero
    private var spans: [Value] = []
    private var idleIconName = "walletSticker:trashIcon:idle"
    private var appliedTextColor: NSColor?

    init(context: any AccountContextProtocol) {
        let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
        let images = LoomImagePipeline()
        self.hostText = hostText
        self.images = images
        loom = WalletStickerChrome.makeLoom(id: "wallet.sticker-trash", context: context, hostText: hostText, images: images)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        images.register("walletSticker:trashIcon:") { name, _, _, deliver in
            let hot = name.hasPrefix("walletSticker:trashIcon:hot")
            let side = NSMakeSize(WalletStickerTrashView.iconSide, WalletStickerTrashView.iconSide)
            deliver(NSImage(cgImage: theme.icons.chatSwiping_delete, size: side).precomposed(hot ? .white : theme.colors.text), true)
            return nil
        }
        if let loom {
            addSubview(loom)
        }
        refreshTheme()
        applyContent()
        publish()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            publish()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        publish()
    }

    func place(at center: NSPoint) {
        anchor = center
        publish()
    }

    func setShown(_ shown: Bool) {
        if !shown {
            setHot(false)
        }
        guard shown != isShown else {
            return
        }
        isShown = shown
        if shown {
            refreshTheme()
        }
        publish()
    }

    func setHot(_ hot: Bool) {
        guard hot != isHot else {
            return
        }
        isHot = hot
        publish()
    }

    private var fullWidth: CGFloat {
        return WalletStickerTrashView.iconInset + WalletStickerTrashView.iconSide + WalletStickerTrashView.textGap + textSize.width + WalletStickerTrashView.iconInset + 4
    }

    private func refreshTheme() {
        let color = theme.colors.text
        guard appliedTextColor != color else {
            return
        }
        appliedTextColor = color
        let rgb = color.usingColorSpace(.sRGB) ?? color
        idleIconName = String(format: "walletSticker:trashIcon:idle:%02lx%02lx%02lx%02lx", Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()), Int((rgb.alphaComponent * 255).rounded()))
    }

    private func applyContent() {
        let text = L.modal.remove
        let attributed = NSAttributedString(string: text, attributes: [.font: WalletStickerTrashView.font, .foregroundColor: NSColor.white])
        let layout = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
        textSize = layout?.size ?? .zero
        guard let loom else {
            return
        }
        if let layout {
            let generation = hostText.register("label", layout.withPaletteIdentity(loom.theme.identity))
            spans = [.record(["text": .string(text), "host": .string("label"), "gen": .int(Int(generation))])]
        } else {
            hostText.unregister("label")
            spans = []
        }
    }

    private func publish() {
        guard let loom else {
            return
        }
        let height = WalletStickerTrashView.height
        let width = fullWidth
        let scale = window?.backingScaleFactor ?? 2
        let size = NSMakeSize(width, height)
        let frame = NSMakeRect(anchor.x - width / 2, anchor.y - height / 2, width, height)
        if self.frame != frame {
            self.frame = frame
        }
        let chip: Value = .record([
            "shown": .bool(isShown),
            "hot": .bool(isHot),
            "full": .double(Double(width)),
            "textW": .double(Double(textSize.width)),
            "textH": .double(Double(textSize.height)),
            "textY": .double(Double(floorToScreenPixels(scale, (height - textSize.height) / 2))),
            "label": .string(L.modal.remove),
            "iconIdle": .string(idleIconName),
            "iconHot": .string("walletSticker:trashIcon:hot"),
        ])
        loom.performPresentationUpdate {
            if loom.frame.size != size {
                loom.frame = NSRect(origin: .zero, size: size)
            }
            loom.runtime.set("smoothText", .bool(WalletStickerChrome.smoothsText(in: window)))
            loom.runtime.set("content", .list(spans))
            loom.runtime.set("chip", chip)
        }
        loom.updateNow()
    }
}
