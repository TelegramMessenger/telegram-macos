import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import Localization
import LoomCore
import LoomUI
import PeerAvatarHooks
import InputDataUI

let walletSendRecipientWidth: CGFloat = 360

@available(macOS 10.15, *)
final class WalletSendRecipientPresenter {
    private struct Key: Equatable {
        let peerId: EnginePeer.Id?
        let name: String
        let username: String?
        let address: String?
        let isLoading: Bool
        let canOpenPeer: Bool
        let theme: String
    }

    var loomView: () -> LoomView? = { nil }
    var introRefresh: (() -> Void)?
    private(set) var layout: WalletLinkedRecipientLayout?
    private(set) var displayedAddress: LoomHostTextLayout?
    private(set) var openingTime: Double?

    private let environment: WalletUIEnvironment
    private let opening: WalletSendOpening
    private let avatars: any FeaturePeerAvatarSource
    private let prefix = "walletSend.recipient." + UUID().uuidString
    private var key: Key?
    private var revision = 0
    private var record: Value = .null
    private var scramble = WalletRecipientAddressScramble()
    private var lastAnimationTimestamp: CFTimeInterval?
    private var timer: Foundation.Timer?
    private var renderedStep: WalletRecipientAddressRenderStep?
    private var liveText: WalletPassiveText?
    private var publishedLive = false
    private var needsPublish = false
    private var openingStarted = false
    private var openingEnded = false

    var isLoadingAddress: Bool {
        return scramble.phase != .ready
    }

    var initialSince: Double {
        return opening.recipientTime != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : -1
    }

    static let finishDuration: Double = 0.15

    init(environment: WalletUIEnvironment, opening: WalletSendOpening, avatars: any FeaturePeerAvatarSource) {
        self.environment = environment
        self.opening = opening
        self.avatars = avatars
    }

    deinit {
        timer?.invalidate()
    }

    private var liveId: String { prefix + ".live" }

    func update(_ recipient: WalletSendRecipientPresentation?, themeKey: String) -> (record: Value, height: Value) {
        advanceAnimation(to: CACurrentMediaTime())
        openingTime = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : opening.recipientTime
        applyContentFilter()
        guard let recipient else {
            reset()
            return (.null, .null)
        }
        if let peer = recipient.peer {
            avatars.update([peer._asPeer()])
        }
        let address = recipient.address.isEmpty ? nil : recipient.address
        scramble.update(peerId: recipient.peer?.id, address: address, isLoading: recipient.isLoading, isOpening: openingTime != nil)
        let name = recipient.peer.map { environment.peerTitle($0._asPeer(), compact: false) } ?? L.wallet.linkedRecipientRowItemGramWallet
        let next = Key(peerId: recipient.peer?.id, name: name, username: recipient.peer?.addressName, address: address, isLoading: recipient.isLoading, canOpenPeer: recipient.canOpenPeer, theme: themeKey)
        let changed = next != key
        if changed {
            key = next
            revision += 1
            let built = WalletLinkedRecipientLayout(environment: environment, peer: recipient.peer, address: address, isLoading: recipient.isLoading, width: walletSendRecipientWidth)
            layout = built
            renderedStep = nil
            record = makeRecord(built, recipient: recipient, themeKey: themeKey)
        }
        updateAddressAnimation(force: changed)
        return (record, .double(Double(layout?.height ?? 0)))
    }

    private func spans(_ text: WalletPassiveText, id: String) -> Value {
        guard let layout = text.layout else {
            LoomHostText.shared.unregister(prefix + id)
            return .list([])
        }
        return LoomHostText.shared.registerWalletSpans(layout, id: prefix + id)
    }

    private func makeRecord(_ layout: WalletLinkedRecipientLayout, recipient: WalletSendRecipientPresentation, themeKey: String) -> Value {
        let name = layout.nameFrame
        let username = layout.usernameFrame
        let address = layout.addressFrame
        let usernameFrame: CGRect = username ?? .zero
        var avatar = ""
        if let peer = recipient.peer {
            avatar = FeaturePeerAvatars.name(peer.id)
        }
        var usernameSpans: Value = .list([])
        if let usernameLayout = layout.usernameLayout {
            usernameSpans = spans(usernameLayout, id: ".username")
        }
        var fields: [String: Value] = [:]
        fields["revision"] = .int(revision)
        fields["key"] = .string(themeKey)
        fields["height"] = .double(Double(layout.height))
        fields["hasPeer"] = .bool(recipient.peer != nil)
        fields["avatar"] = .string(avatar)
        fields["avatarY"] = .double(Double(layout.avatarFrame.minY))
        fields["nameSpans"] = spans(layout.nameLayout, id: ".name")
        fields["hasUsername"] = .bool(username != nil)
        fields["usernameSpans"] = usernameSpans
        fields["addressSpans"] = spans(layout.addressLayout, id: ".address")
        fields["canInfo"] = .bool(layout.canOpenInfo)
        fields["canOpenPeer"] = .bool(recipient.canOpenPeer)
        fields["label"] = .string(layout.accessibilityName)
        fields["value"] = .string(layout.accessibilityValue)
        addFrame(name, prefix: "name", to: &fields)
        addFrame(usernameFrame, prefix: "username", to: &fields)
        addFrame(address, prefix: "address", to: &fields)
        return .record(LoomRecord(fields))
    }

    private func addFrame(_ frame: CGRect, prefix: String, to fields: inout [String: Value]) {
        fields[prefix + "X"] = .double(Double(frame.minX))
        fields[prefix + "Y"] = .double(Double(frame.minY))
        fields[prefix + "W"] = .double(Double(frame.width))
        fields[prefix + "H"] = .double(Double(frame.height))
    }

    private func reset() {
        layout = nil
        key = nil
        record = .null
        timer?.invalidate()
        timer = nil
        lastAnimationTimestamp = nil
        displayedAddress = nil
        liveText = nil
        for id in [".name", ".username", ".address"] {
            LoomHostText.shared.unregister(prefix + id)
        }
        publish()
        introRefresh?()
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
        introRefresh = nil
        key = nil
        record = .null
        for id in [".name", ".username", ".address", ".live"] {
            LoomHostText.shared.unregister(prefix + id)
        }
        publishedLive = false
    }

    func applyContentFilter() {
        guard let view = loomView() else {
            return
        }
        let filter = presentation.contentFilter
        let identity = filter.isIdentity ? nil : AnyHashable(filter)
        if view.theme.hostTextContentFilter?.id != identity {
            view.theme.hostTextContentFilter = identity.map { LoomHostTextContentFilter(id: $0, applyBGRA: filter.applyBGRA) }
        }
    }

    func finishing(start: Double, from time: Double) {
        guard let view = loomView() else {
            return
        }
        let steps = 20
        let samples = (0 ... steps).map { index -> (time: Double, k: Double) in
            let progress = Double(index) / Double(steps)
            let eased = progress * progress * (3 - 2 * progress)
            return (progress, Double(walletRecipientOpeningK(time + (2.1 - time) * eased)))
        }
        view.runtime.set("recipientFinish", .record([
            "since": .double(start),
            "times": .list(samples.map { .double($0.time) }),
            "y": .list(samples.map { .double(26 * $0.k) }),
            "scale": .list(samples.map { .double(1 - 0.07 * $0.k) }),
        ]))
    }

    func windowAvailable() {
        applyContentFilter()
        guard layout != nil else {
            return
        }
        updateAddressAnimation(force: false)
        publish()
    }

    func updateOpening(time: Double?) {
        advanceAnimation(to: CACurrentMediaTime())
        openingTime = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : time
        if let time = openingTime {
            if !openingStarted, let view = loomView() {
                view.runtime.set("recipientSince", .double(CACurrentMediaTime() - time))
                openingStarted = true
            }
        } else if !openingEnded, let view = loomView() {
            view.runtime.set("recipientSince", .double(-1))
            view.runtime.set("recipientFinish", .record(["since": .double(-1), "times": .list([.double(0), .double(1)]), "y": .list([.double(0), .double(0)]), "scale": .list([.double(1), .double(1)])]))
            openingEnded = true
        }
        updateAddressAnimation(force: false)
        introRefresh?()
        if openingTime == nil {
            publish()
        }
    }

    private func advanceAnimation(to timestamp: CFTimeInterval) {
        guard let previousTimestamp = lastAnimationTimestamp else {
            return
        }
        lastAnimationTimestamp = timestamp
        scramble.advance(by: max(0, timestamp - previousTimestamp), isOpening: openingTime != nil)
    }

    private func updateAddressAnimation(force: Bool) {
        let timestamp = CACurrentMediaTime()
        advanceAnimation(to: timestamp)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            scramble.skipReveal()
            openingTime = nil
            introRefresh?()
        }
        updateAddressText(force: force)
        let hasWindow = loomView()?.window != nil
        if scramble.phase != .ready && hasWindow && !reduceMotion && openingTime == nil {
            if timer == nil {
                lastAnimationTimestamp = timestamp
                let timer = Foundation.Timer(timeInterval: 0.035, repeats: true, block: { [weak self] _ in
                    self?.updateAddressAnimation(force: false)
                })
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        } else {
            timer?.invalidate()
            timer = nil
            lastAnimationTimestamp = openingTime != nil && hasWindow ? timestamp : nil
        }
    }

    private func updateAddressText(force: Bool) {
        guard let layout else {
            return
        }
        let step = scramble.renderStep(layout.addressLayout.attributedString.string)
        guard force || step != renderedStep else {
            return
        }
        renderedStep = step
        guard scramble.phase != .ready else {
            show(layout.addressLayout, live: false)
            return
        }
        let source = layout.addressLayout.attributedString
        let text = NSMutableAttributedString(attributedString: source)
        var index = 0
        for (character, isSettled) in scramble.displayedCharacters(source.string) {
            let length = String(character).utf16.count
            if !isSettled {
                let color = (source.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor) ?? theme.colors.text
                text.replaceCharacters(in: NSMakeRange(index, length), with: String(character))
                text.addAttribute(.foregroundColor, value: color.withMultipliedAlpha(0.35), range: NSMakeRange(index, length))
            }
            index += length
        }
        show(layout.makeAddressLayout(text), live: true)
    }

    private func show(_ address: WalletPassiveText, live: Bool) {
        displayedAddress = address.layout
        liveText = live ? address : nil
        publish()
        introRefresh?()
    }

    private func publish() {
        guard openingTime == nil, let view = loomView() else {
            needsPublish = true
            return
        }
        needsPublish = false
        if let live = liveText?.layout {
            view.runtime.set("recipientLive", LoomHostText.shared.registerWalletSpans(live, id: liveId))
            publishedLive = true
        } else if publishedLive {
            view.runtime.set("recipientLive", .list([]))
            LoomHostText.shared.unregister(liveId)
            publishedLive = false
        }
    }
}

@available(macOS 10.15, *)
final class WalletSendRecipientIntroControl: LoomHostFramedControl {
    private class Plain: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }

    private final class Container: NSView {
        var movedToWindow: (() -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                movedToWindow?()
            }
        }
    }

    private final class Backdrop: Plain {
        var color = NSColor.clear {
            didSet {
                needsDisplay = true
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard bounds.width > 1, bounds.height > 1 else {
                return
            }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSMakeRect(0, 0, bounds.width - WalletLinkedRecipientLayout.infoSize - WalletLinkedRecipientLayout.infoTrailing, bounds.height)).addClip()
            color.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private let container = Container()
    private let card = Plain()
    private let backdrop = Backdrop()
    private let presenter: WalletSendRecipientPresenter
    private let avatars: any FeaturePeerAvatarSource
    private var intro: WalletSendRecipientIntroView?
    private var introPeerId: EnginePeer.Id?
    private var avatarKey: String?
    private var avatarImage: CGImage?
    private var avatarRequest: LoomImageRequest?

    init(presenter: WalletSendRecipientPresenter, avatars: any FeaturePeerAvatarSource) {
        self.presenter = presenter
        self.avatars = avatars
        container.wantsLayer = true
        card.wantsLayer = true
        container.isHidden = true
        container.addSubview(card)
        card.addSubview(backdrop)
        container.movedToWindow = { [weak presenter] in presenter?.windowAvailable() }
        presenter.introRefresh = { [weak self] in self?.refresh() }
    }

    deinit {
        avatarRequest?.cancel()
    }

    var view: NSView { container }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        presenter.introRefresh = { [weak self] in self?.refresh() }
        presenter.applyContentFilter()
        refresh()
    }

    func slotChanged(_ frame: CGRect) {
        container.frame = frame
        refresh()
    }

    private func hide() {
        container.isHidden = true
        intro?.removeFromSuperview()
        intro = nil
        introPeerId = nil
        card.layer?.transform = CATransform3DIdentity
    }

    private func loadAvatar(_ layout: WalletLinkedRecipientLayout) {
        let key = layout.peer.map { FeaturePeerAvatars.name($0.id) } ?? "ton"
        guard key != avatarKey else {
            return
        }
        avatarKey = key
        avatarImage = nil
        avatarRequest?.cancel()
        avatarRequest = nil
        let scale = container.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard layout.peer != nil else {
            avatarImage = NSImage(named: "Wallet_Ton")?.precomposed(scale: scale)
            return
        }
        avatarRequest = avatars.loadImage(key, size: CGSize(width: walletRecipientAvatarSize, height: walletRecipientAvatarSize), scale: scale) { [weak self] image, _ in
            DispatchQueue.main.async {
                guard let self, self.avatarKey == key else {
                    return
                }
                self.avatarImage = image
                self.refresh()
            }
        }
    }

    private func refresh() {
        guard let time = presenter.openingTime, let layout = presenter.layout, container.frame.width > 0 else {
            hide()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.isHidden = false
        let peerId = layout.peer?.id
        if intro == nil || introPeerId != peerId {
            intro?.removeFromSuperview()
            let created = WalletSendRecipientIntroView(frame: .zero)
            card.addSubview(created)
            intro = created
            introPeerId = peerId
            avatarKey = nil
        }
        guard let intro else {
            CATransaction.commit()
            return
        }
        let cardFrame = NSMakeRect(WalletLinkedRecipientLayout.horizontalInset, 0, container.frame.width - WalletLinkedRecipientLayout.horizontalInset * 2, layout.height)
        card.frame = cardFrame
        backdrop.frame = card.bounds
        backdrop.color = theme.colors.grayBackground
        intro.frame = card.bounds
        var title = [(layout.nameLayout, layout.nameFrame)]
        if let username = layout.usernameLayout, let frame = layout.usernameFrame {
            title.append((username, frame))
        }
        intro.updateTitle(title, primary: theme.colors.text, secondary: theme.colors.grayText)
        intro.updateAddress(presenter.displayedAddress, frame: layout.addressFrame, loading: presenter.isLoadingAddress)
        loadAvatar(layout)
        intro.updateAvatar(avatarImage, frame: layout.avatarFrame)
        intro.update(time: time)
        if let cardLayer = card.layer {
            cardLayer.transform = walletRecipientOpeningTransform(time: time, layer: cardLayer)
        }
        CATransaction.commit()
    }
}
