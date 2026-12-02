import Cocoa
import TGUIKit
import LoomCore
import LoomUI
import TelegramMedia
import TelegramTheme

private let walletCommentLockSize: CGFloat = 24
private let walletCommentLockOpenFrame: Int32 = 10
private let walletCommentLockClosedFrame: Int32 = 29

private final class WalletCommentLockPlayer: LottiePlayerView {
    private var displayedEncrypted: Bool?
    private var displayedColor: NSColor?
    private let lockData = Bundle.module.url(forResource: "WalletCommentLock", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }

    func update(encrypted: Bool, enabled: Bool) {
        layer?.opacity = enabled ? 1 : 0.5
        let color = encrypted ? walletClassicAccent : theme.colors.grayIcon
        guard displayedEncrypted != encrypted || displayedColor != color else { return }
        let policy: LottiePlayPolicy
        if let displayedEncrypted, displayedEncrypted != encrypted, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let range: ClosedRange<Int32> = encrypted ? walletCommentLockOpenFrame ... walletCommentLockClosedFrame : 0 ... walletCommentLockOpenFrame
            policy = .loopAt(firstStart: range.lowerBound, range: range)
        } else {
            let frame = encrypted ? walletCommentLockClosedFrame : walletCommentLockOpenFrame
            policy = .loopAt(firstStart: frame, range: (frame - 1) ... frame)
        }
        let animation = lockData.map { data in
            LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle("WalletCommentLock"), size: NSMakeSize(walletCommentLockSize, walletCommentLockSize)), cachePurpose: .none, playPolicy: policy, maximumFps: 60, colors: [LottieColor(keyPath: "", color: color)])
        }
        set(animation, reset: true, saveContext: false, animated: false)
        displayedEncrypted = encrypted
        displayedColor = color
    }
}

final class WalletCommentLockLoomControl: LoomNativeControl {
    private let player = WalletCommentLockPlayer(frame: NSMakeRect(0, 0, walletCommentLockSize, walletCommentLockSize))

    static func make(_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        guard element.style.image == "walletCommentLock.open" || element.style.image == "walletCommentLock.closed" else { return nil }
        return WalletCommentLockLoomControl()
    }

    private init() {
        player.isEventLess = true
    }

    var view: NSView { player }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        player.update(encrypted: element.style.image == "walletCommentLock.closed", enabled: !element.style.disabled)
    }
}
