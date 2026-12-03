import Cocoa
import TGUIKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore

private final class PeerInfoVerifyTitleInteraction: Control {
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        userInteractionEnabled = false
        isAccessibilityDecorative = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        if !event.modifierFlags.contains(.shift) {
            window?.makeFirstResponder(nil)
        }
        super.mouseDown(with: event)
    }
}

final class PeerInfoVerifyLoomView: View {
    static let source = LoomScreenSource.bundled(id: "peer.info.verify", bundle: .module)

    private let session: PeerInfoVerifyLoomSession
    private let loomView: LoomView
    private let chipBackground = Control()
    private let titleInteraction = PeerInfoVerifyTitleInteraction(frame: .zero)

    private init(session: PeerInfoVerifyLoomSession, loomView: LoomView) {
        self.session = session
        self.loomView = loomView
        super.init(frame: .zero)
        layer?.masksToBounds = true
        chipBackground.layer?.cornerRadius = 13
        chipBackground.isEventLess = true
        chipBackground.addSubview(session.avatar)
        addSubview(chipBackground)
        addSubview(loomView)
        addSubview(titleInteraction)
        session.didPublish = { [weak self] in self?.updateChip() }
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func make(environment: LoomUIEnvironment) -> PeerInfoVerifyLoomView? {
        guard let document = try? source.bundledDocument(), PeerInfoVerifyLoomLibrary.supports(document) else { return nil }
        var context = environment.tracksTheme ? environment.refreshTheme() : environment.context
        let session = PeerInfoVerifyLoomSession(paletteIdentity: context.theme.identity)
        context.libraries = context.libraries.merged(with: PeerInfoVerifyLoomLibrary.make(session: session))
        let loomView = LoomView(
            document: document,
            context: context,
            initialState: ["data": session.record],
            media: { [weak session] element, _ in
                session?.media(element.style.image)
            },
            trust: .app,
            hostTextRegistry: session.registry
        )
        loomView.backgroundToken = document.meta["background"]?.asString ?? "clear"
        loomView.acceptsFocus = false
        loomView.structuralAnimation = 0
        loomView.scrollElasticity = .none
        loomView.passesThroughUnpainted = true
        loomView.shouldScroll = { _ in false }
        loomView.layer?.masksToBounds = false
        return PeerInfoVerifyLoomView(session: session, loomView: loomView)
    }

    func bind(context: any AccountContextProtocol, peer: EnginePeer, fileId: Int64) {
        session.bind(context: context, peer: peer, fileId: fileId)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutLoom()
    }

    override func layout() {
        super.layout()
        layoutLoom()
    }

    private func layoutLoom() {
        if loomView.frame != bounds {
            loomView.frame = bounds
        }
        session.setSize(bounds.size)
        updateChip()
    }

    private func updateChip() {
        if loomView.hasPendingUpdate {
            loomView.updateNow()
        }
        if let element = loomView.element(id: "chip"), let avatar = loomView.element(id: "avatar"),
           let name = loomView.element(id: "name"), let fill = session.chipFill {
            let frame = loomView.rect(of: element)
            chipBackground.background = fill
            chipBackground.frame = frame
            session.avatar.frame = loomView.rect(of: avatar).offsetBy(dx: -frame.minX, dy: -frame.minY)
            titleInteraction.frame = loomView.rect(of: name)
        } else {
            chipBackground.frame = .zero
            titleInteraction.frame = .zero
        }
    }
}
