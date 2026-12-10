import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import ChatHistoryModel
import InputDataUI
import LoomCore
import LoomUI

final class ChatRemovalUndoView {
    static let height: CGFloat = 44

    private let screen: LoomEmbeddedScreen
    private var toast: PendingChatRemovalToast?
    private var seconds = 0
    private var timer: SwiftSignalKit.Timer?
    private var undo: (() -> Void)?

    var view: LoomView { screen.view }

    init?(frame: NSRect, context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.removal-undo", bundle: .module), environment: environment, account: context, frame: frame, images: CountdownImages()) else { return nil }
        self.screen = screen
        screen.onEvent = { [weak self] event, _ in
            if event == "undo" { self?.undo?() }
        }
    }

    deinit {
        timer?.invalidate()
    }

    func stopHandlingUndo() {
        undo = nil
    }

    func update(toast: PendingChatRemovalToast, undo: @escaping () -> Void) {
        self.undo = undo
        guard self.toast != toast else { return }
        let previous = seconds
        self.toast = toast
        let now = CACurrentMediaTime()
        let remaining = max(0, toast.deadline - now)
        seconds = max(1, Int(ceil(remaining)))
        let accent = ChatListChromeLoomLibrary.hex(TelegramThemeHooks.shared.darkAppearance().colors.accent)
        screen.handle("toast", [
            .string(toast.text), .string(accent), .double(toast.deadline),
            .double(remaining), .double(min(1, remaining / toast.duration)),
            .int(seconds), .int(previous), .double(now),
        ])
        scheduleTick()
    }

    private func scheduleTick() {
        timer?.invalidate()
        timer = nil
        guard let toast else { return }
        let remaining = toast.deadline - CACurrentMediaTime()
        guard remaining > 1 else { return }
        let untilNext = remaining - floor(remaining)
        let timer = SwiftSignalKit.Timer(timeout: untilNext > 0.001 ? untilNext : 1, repeat: false, completion: { [weak self] in
            self?.updateSeconds()
            self?.scheduleTick()
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }

    private func updateSeconds() {
        guard let toast else { return }
        let now = CACurrentMediaTime()
        let next = max(1, Int(ceil(toast.deadline - now)))
        guard next != seconds else { return }
        let previous = seconds
        seconds = next
        screen.handle("tick", [.int(next), .int(previous), .double(now)])
    }
}

private final class CountdownImages: LoomImageSource {
    private static let prefix = "undo-digit:"
    private static let size = NSSize(width: 30, height: 30)
    private var images: [Int: CGImage] = [:]
    private var imageScale: CGFloat = 0

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name), let value = Int(name.dropFirst(Self.prefix.count)), (1...5).contains(value) else {
            update(nil, false)
            return nil
        }
        if imageScale != scale {
            images.removeAll()
            imageScale = scale
        }
        let image = images[value] ?? countdownDigitImage(value, size: Self.size, scale: scale)
        images[value] = image
        update(image, false)
        return nil
    }
}

private func countdownDigitImage(_ value: Int, size: NSSize, scale: CGFloat) -> CGImage? {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(value)", attributes: [.font: NSFont.normal(.title), .foregroundColor: NSColor.white]))
    let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    return generateImage(size, scale: scale, rotatedContext: { size, ctx in
        ctx.clear(size.bounds)
        ctx.translateBy(x: size.width / 2, y: size.height / 2)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = NSMakePoint(-glyphBounds.midX, glyphBounds.midY)
        CTLineDraw(line, ctx)
    })
}
