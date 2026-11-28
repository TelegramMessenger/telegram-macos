import Cocoa
import TGUIKit

private final class ProfileAvatarMorphOverlay: View {
    var resized: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed {
            resized?()
        }
    }
}

final class ProfileAvatarMorph {
    struct End {
        let view: NSView
        let rect: NSRect
        let image: CGImage?
        let cornerRadius: CGFloat
    }

    private let overlay: ProfileAvatarMorphOverlay
    private let hidden: [NSView]
    private var transition: ModalMorphTransition?
    private var watch: SharedDisplayLinkDriver.Link?
    private var finished = false
    private static weak var active: ProfileAvatarMorph?

    private init(host: NSView, hidden: [NSView]) {
        self.overlay = ProfileAvatarMorphOverlay(frame: host.bounds)
        self.hidden = hidden
        overlay.isEventLess = true
        overlay.autoresizingMask = [.width, .height]
        overlay.alphaValue = 0
        host.addSubview(overlay)
    }

    static func cancelActive() {
        active?.cancel()
    }

    static func start(host: NSView, opening: Bool, chat: End, profile: End, isCurrent: @escaping () -> Bool) -> ProfileAvatarMorph? {
        cancelActive()
        let morph = ProfileAvatarMorph(host: host, hidden: [chat.view, profile.view])
        guard morph.run(opening: opening, chat: chat, profile: profile) else {
            return nil
        }
        active = morph
        morph.watch = SharedDisplayLinkDriver.shared.add { [weak morph] _ in
            if !isCurrent() {
                morph?.cancel()
            }
        }
        return morph
    }

    private func run(opening: Bool, chat: End, profile: End) -> Bool {
        let chatRect = overlay.convert(chat.rect, from: nil)
        let profileRect = overlay.convert(profile.rect, from: nil)
        let clear = NSColor.clear.cgColor
        let landed: () -> Void = { self.finish() }
        if opening {
            transition = ModalMorphTransition.open(host: overlay, realView: nil, liveContent: nil, controlImage: chat.image, modalImage: profile.image,
                                                   backgroundColor: clear, cornerRadius: profile.cornerRadius, controlCornerRadius: chat.cornerRadius,
                                                   from: chatRect, to: profileRect, completion: landed)
        } else {
            transition = ModalMorphTransition.close(host: overlay, realView: nil, liveContent: nil, controlImage: chat.image, modalImage: profile.image,
                                                    backgroundColor: clear, cornerRadius: profile.cornerRadius, controlCornerRadius: chat.cornerRadius,
                                                    to: chatRect, from: profileRect, completion: landed)
        }
        guard transition != nil, !finished else {
            finish()
            return false
        }
        CATransaction.flush()
        overlay.alphaValue = 1
        overlay.resized = { [weak self] in
            self?.cancel()
        }
        for view in hidden {
            view.alphaValue = 0
        }
        return true
    }

    func cancel() {
        transition?.cancel()
        finish()
    }

    private func finish() {
        guard !finished else {
            return
        }
        finished = true
        transition = nil
        watch?.invalidate()
        watch = nil
        overlay.resized = nil
        overlay.removeFromSuperview()
        for view in hidden {
            view.alphaValue = 1
        }
    }
}
