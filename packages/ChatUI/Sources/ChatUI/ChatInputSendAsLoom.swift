import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Localization
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum ChatInputLoomSpring {
    static func displacement(mass: Double, stiffness: Double, damping: Double, at t: Double) -> Double {
        let omega = sqrt(stiffness / mass)
        let zeta = damping / (2 * sqrt(stiffness * mass))
        if zeta < 1 {
            let wd = omega * sqrt(1 - zeta * zeta)
            return exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
        } else if zeta == 1 {
            return (1 + omega * t) * exp(-omega * t)
        } else {
            let r1 = -omega * (zeta - sqrt(zeta * zeta - 1))
            let r2 = -omega * (zeta + sqrt(zeta * zeta - 1))
            return (r2 * exp(r1 * t) - r1 * exp(r2 * t)) / (r2 - r1)
        }
    }

    static func settling(mass: Double, stiffness: Double, damping: Double) -> Double {
        let animation = CASpringAnimation(keyPath: "transform")
        animation.mass = CGFloat(mass)
        animation.stiffness = CGFloat(stiffness)
        animation.damping = CGFloat(damping)
        animation.initialVelocity = 0
        return animation.settlingDuration
    }

    static let bounceSettling = settling(mass: 5, stiffness: 900, damping: 88)

    static func bounce(from: Double, to: Double, samples: Int = 60) -> (values: [Value], times: [Value]) {
        let steps = (0 ... samples).map { Double($0) / Double(samples) }
        let values: [Value] = steps.map { step in
            .double(to + (from - to) * displacement(mass: 5, stiffness: 900, damping: 88, at: step * bounceSettling))
        }
        return (values, steps.map { .double($0) })
    }

    static func legacy(from: Double, to: Double, samples: Int = 40) -> [Double] {
        (0 ... samples).map { step in
            to + (from - to) * displacement(mass: 3, stiffness: 1000, damping: 500, at: 0.5 * Double(step) / Double(samples))
        }
    }

    static func times(samples: Int = 40) -> [Value] {
        (0 ... samples).map { .double(Double($0) / Double(samples)) }
    }
}

final class ChatInputSendAsLoomHost {
    private struct Item {
        let key: Int
        let peerId: PeerId?
        var leaving: Bool
        var appearSince: Double
        var leaveSince: Double
    }

    let screen: ChatInputPartScreen
    let container = ChatInputButtonsLoomContainer()
    var onTap: (() -> Void)?
    private let avatars: LoomPeerAvatars
    private var items: [Item] = []
    private var nextKey = 0
    private var photoSize: CGFloat = 30
    private var last: Value = .null
    private var size: NSSize
    private var off = false
    private var anim = false
    var label: String = L.chat.sendAsHeader {
        didSet {
            if label != oldValue {
                push(size: size)
            }
        }
    }

    static let switchDuration: Double = 0.3

    init?(context: any AccountContextProtocol, size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let avatars = LoomPeerAvatars(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(13) })
        let frame = NSRect(origin: .zero, size: size)
        weak var owner: ChatInputSendAsLoomHost?
        let libraries = ChatInputPartsLoomLibrary.sendAs { owner }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.sendas", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], libraries: libraries, images: avatars) else { return nil }
        self.screen = screen
        self.avatars = avatars
        self.size = size
        container.frame = frame
        container.autoresizingMask = [.width, .height]
        owner = self
    }

    func mount() {
        screen.view.frame = container.bounds
        screen.view.autoresizingMask = [.width, .height]
        if screen.view.superview !== container {
            container.addSubview(screen.view)
        }
    }

    var isVisible: Bool {
        !off
    }

    func set(visible: Bool, animated: Bool) {
        guard off == visible else { return }
        if !visible, anim != animated {
            anim = animated
            push(size: size)
            screen.updateNow()
        }
        off = !visible
        anim = animated
        push(size: size)
    }

    func switchTo(_ peer: Peer?, photoSize: CGFloat, animated: Bool, animatesIn: Bool, size: NSSize) {
        self.photoSize = photoSize
        if let peer {
            avatars.update([peer])
        }
        let now = CACurrentMediaTime()
        var kept: [Item] = []
        for var item in items {
            if item.leaving {
                kept.append(item)
            } else if animated {
                item.leaving = true
                item.leaveSince = now
                kept.append(item)
                let key = item.key
                DispatchQueue.main.asyncAfter(deadline: .now() + ChatInputSendAsLoomHost.switchDuration) { [weak self] in
                    self?.finishLeaving(key)
                }
            }
        }
        nextKey += 1
        kept.append(Item(key: nextKey, peerId: peer?.id, leaving: false, appearSince: animatesIn ? now : 0, leaveSince: 0))
        items = kept
        push(size: size)
    }

    private func finishLeaving(_ key: Int) {
        guard items.contains(where: { $0.key == key && $0.leaving }) else { return }
        items.removeAll { $0.key == key }
        push(size: size)
    }

    func layout(size: NSSize) {
        push(size: size)
    }

    private func push(size: NSSize) {
        self.size = size
        let bounce = ChatInputLoomSpring.bounce(from: 0.1, to: 1)
        let shrink = ChatInputLoomSpring.bounce(from: 1, to: 0.1)
        let side = photoSize
        let x: CGFloat
        let y: CGFloat
        if side == 30 {
            x = size.width - side
            y = round((size.height - side) / 2)
        } else {
            x = round((size.width - side) / 2)
            y = round((size.height - side) / 2)
        }
        let records: [Value] = items.map { item in
            let since = item.leaving ? item.leaveSince : item.appearSince
            let timeline = item.leaving ? shrink : bounce
            return .record(LoomRecord([
                "key": .int(item.key),
                "avatar": .string(item.peerId.map(LoomPeerAvatars.name) ?? ""),
                "x": .double(Double(x)),
                "y": .double(Double(y)),
                "side": .double(Double(side)),
                "scale": .double(item.leaving ? 0.1 : 1),
                "ks": since > 0 ? .list(timeline.values) : .list([]),
                "kt": since > 0 ? .list(timeline.times) : .list([]),
                "since": .double(since),
            ]))
        }
        let value: Value = .record(LoomRecord([
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "d": .double(ChatInputSendAsLoomHost.switchDuration),
            "items": .list(records),
            "label": .string(label),
            "off": .bool(off),
            "anim": .bool(anim),
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}
