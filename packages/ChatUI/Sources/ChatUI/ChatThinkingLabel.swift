import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import AvatarUI

struct ChatThinkingHandoff {
    let key: AnyHashable
    let layout: TextViewLayout
    let frame: NSRect
    let time: CFTimeInterval

    static var last: ChatThinkingHandoff?

    static func take(_ key: AnyHashable) -> ChatThinkingHandoff? {
        guard let last, last.key == key, CACurrentMediaTime() - last.time < 2 else {
            return nil
        }
        self.last = nil
        return last
    }
}

final class ChatThinkingLabel: View {
    private let textView = TextView()
    private var target: String?
    private var scrambleStart: CFTimeInterval?
    private var ticker: ChatDictationRevealTicker?
    private var dotsTimer: Foundation.Timer?
    private var dotsPhase = 1
    var source: () -> String? = { nil }
    var attributes: [NSAttributedString.Key: Any] = [:]
    var handoffKey: AnyHashable?
    var scrambles = true
    var openPeer: ((PeerId) -> Void)?
    private var avatars: [AvatarControl] = []
    private var avatarPeers: [PeerId] = []

    var avatarsWidth: CGFloat {
        guard !avatars.isEmpty else {
            return 0
        }
        return ChatRowItem.inlineAvatarSize + CGFloat(avatars.count - 1) * ChatRowItem.inlineAvatarStep + 6
    }

    func setAvatars(_ peers: [Peer], account: Account, background: NSColor, animated: Bool) {
        let ids = peers.map(\.id)
        let previousIds = avatarPeers
        let previous = Set(previousIds)
        while avatars.count > peers.count {
            let avatar = avatars.removeLast()
            performSubviewRemoval(avatar, animated: animated, scale: true)
        }
        while avatars.count < peers.count {
            let avatar = AvatarControl(font: .avatar(8))
            avatar.wantsLayer = true
            let position = avatars.count
            avatar.set(handler: { [weak self] _ in
                guard let self, position < self.avatarPeers.count else {
                    return
                }
                self.openPeer?(self.avatarPeers[position])
            }, for: .Click)
            addSubview(avatar)
            avatars.append(avatar)
        }
        avatarPeers = ids
        let size = ChatRowItem.inlineAvatarSize
        let lineHeight = max(textView.frame.height, frame.height)
        for (index, avatar) in avatars.enumerated() {
            avatar.frame = NSMakeRect(CGFloat(index) * ChatRowItem.inlineAvatarStep, floorToScreenPixels((lineHeight - size) / 2), size, size)
            avatar.layer?.zPosition = CGFloat(10 - index)
            avatar.layer?.cornerRadius = size / 2
            avatar.layer?.borderWidth = index == 0 ? 0 : 1.5
            avatar.layer?.borderColor = background.cgColor
            if index >= previousIds.count || previousIds[index] != ids[index] {
                avatar.setPeer(account: account, peer: peers[index], message: nil)
            }
            if animated, !previous.contains(ids[index]) {
                let delay = 0.06 * Double(index)
                avatar.layer?.animateAlpha(from: 0, to: 1, duration: 0.2 + delay)
                avatar.layer?.animateScaleSpring(from: 0.4, to: 1, duration: 0.45, delay: delay, bounce: true)
            }
        }
        render()
    }

    func avatarFrames(in view: NSView) -> [PeerId: NSRect] {
        var frames: [PeerId: NSRect] = [:]
        for (avatar, id) in zip(avatars, avatarPeers) where !avatar.isHidden {
            frames[id] = convert(avatar.frame, to: view)
        }
        return frames
    }

    func hideAvatars() {
        for avatar in avatars {
            avatar.isHidden = true
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        addSubview(textView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, dotsTimer == nil {
            let timer = Foundation.Timer(timeInterval: 0.42, repeats: true) { [weak self] _ in
                self?.stepDots()
            }
            RunLoop.main.add(timer, forMode: .common)
            dotsTimer = timer
        } else if window == nil {
            dotsTimer?.invalidate()
            dotsTimer = nil
            stopScramble()
        }
    }

    func refresh() {
        guard let text = source(), !text.isEmpty else {
            return
        }
        if !scrambles {
            if target != text {
                target = text
                stopScramble()
                render()
            }
        } else if let target, target != text, window != nil {
            self.target = text
            startScramble()
        } else if target == nil {
            self.target = text
            render()
        }
    }

    private func stepDots() {
        dotsPhase = dotsPhase % 3 + 1
        refresh()
        if ticker == nil {
            render()
        }
    }

    private func startScramble() {
        stopScramble()
        scrambleStart = CACurrentMediaTime()
        ticker = ChatDictationRevealTicker(view: self) { [weak self] in
            self?.render()
        }
        render()
    }

    private func stopScramble() {
        ticker?.invalidate()
        ticker = nil
        scrambleStart = nil
    }

    private func render() {
        guard let target else {
            return
        }
        var text = target
        if let start = scrambleStart {
            let frame = ChatHeaderBubblesView.scrambledTitle(target, elapsed: CACurrentMediaTime() - start)
            text = frame.text
            if frame.done {
                stopScramble()
            }
        }
        var hidden = attributes
        hidden[.foregroundColor] = NSColor.clear
        let string = NSMutableAttributedString(string: text, attributes: attributes)
        string.append(NSAttributedString(string: String(repeating: ".", count: dotsPhase), attributes: attributes))
        string.append(NSAttributedString(string: String(repeating: ".", count: 3 - dotsPhase), attributes: hidden))
        let layout = TextViewLayout(string, maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        textView.update(layout)
        textView.setFrameOrigin(NSMakePoint(avatarsWidth, 0))
        textView.setIsTextShimmering(true)
        if let handoffKey, let row = superview {
            ChatThinkingHandoff.last = ChatThinkingHandoff(key: handoffKey, layout: layout, frame: convert(textView.frame, to: row), time: CACurrentMediaTime())
        }
    }

    deinit {
        dotsTimer?.invalidate()
        ticker?.invalidate()
    }
}
