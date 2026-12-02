import Cocoa
import AppAnalytics
import ChatHistoryModel
import ChatUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

enum ChannelParticipantLoomLibrary {
    private final class SaveRequest {
        let disposable = MetaDisposable()

        deinit {
            disposable.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, participant: RenderedChannelParticipant, analyticsContext: AnalyticsContext?) -> (state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory, measure: LoomNativeControlMeasure) {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelParticipant])
        let request = SaveRequest()
        let peer = participant.peer._asPeer()
        let initialTag = participant.participant.rank ?? ""
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: peer.id)
            .restricting(peerId: participant.participant.peerId)

        libraries.implementSource("channelParticipant.ready") { [weak context] _, _, update in
            guard let context else { return {} }
            let signal = context.account.viewTracker.peerView(peerId)
                |> map { peerViewMainPeer($0) is TelegramChannel }
                |> filter { $0 }
                |> take(1)
                |> deliverOnMainQueue
            let disposable = signal.start(next: { update(.bool($0)) })
            return { disposable.dispose() }
        }
        libraries.implementAction("channelParticipant.saveTag") { [weak context] args, call in
            let event = args[0].text
            guard let context else {
                call.send(event, [.string("error")])
                return
            }
            let tag = args[1].text
            let presentation = origin.beginPresentation()
            defer { presentation.end() }

            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            let update = context.peerChannelMemberCategoriesContextsManager.updateChatRank(peerId: peerId, memberId: peer.id, rank: tag.isEmpty ? nil : tag, participant: participant)
            var settled = false
            func reply(_ status: String) {
                guard !settled else { return }
                settled = true
                call.send(event, [.string(status)])
            }
            let tracked = update |> deliverOnMainQueue |> afterDisposed {
                DispatchQueue.main.async { reply("cancelled") }
            }
            request.disposable.set(origin.preservingPresentation(showModalProgress(signal: tracked, for: window)).start(error: { _ in
                reply("error")
            }, completed: {
                reply("success")
            }))
        }

        let rankType: AdminBadgeType
        if case .creator = participant.participant {
            rankType = .owner
        } else {
            rankType = participant.participant.adminInfo != nil ? .admin : .none
        }
        let preview = TagPreviewMedia(context: context, peer: peer, rankType: rankType)
        let media: LoomNativeControlFactory = { element, _ in
            guard element.style.image.hasPrefix(TagPreviewMedia.prefix) else { return nil }
            return TagPreviewControl(preview: preview)
        }
        let measure: LoomNativeControlMeasure = { element, width in
            guard let message = preview.message(source: element.style.image, width: width) else { return nil }
            return CGSize(width: width, height: message.height)
        }
        return ([
            "initialTag": .string(initialTag),
            "tagInput": .string(initialTag),
            "memberName": .string(peer.compactDisplayTitle),
            "isSelf": .bool(peer.id == context.peerId),
        ], libraries, media, measure)
    }
}

private final class TagPreviewMedia {
    static let prefix = "member-tag:"
    private weak var context: (any AccountContextProtocol)?
    private let peer: Peer
    private let rankType: AdminBadgeType
    private var cachedMessage: TagPreviewMessage?

    init(context: any AccountContextProtocol, peer: Peer, rankType: AdminBadgeType) {
        self.context = context
        self.peer = peer
        self.rankType = rankType
    }

    func message(source: String, width: CGFloat) -> TagPreviewMessage? {
        guard source.hasPrefix(Self.prefix), width.isFinite, width > 0, let context else { return nil }
        let tag = String(source.dropFirst(Self.prefix.count))
        let presentation = theme
        if let cachedMessage, cachedMessage.tag == tag, cachedMessage.width == width, cachedMessage.presentation === presentation {
            return cachedMessage
        }
        let message = TagPreviewMessage(width: width, context: context, peer: peer, tag: tag, rankType: rankType, presentation: presentation)
        cachedMessage = message
        return message
    }
}

private final class TagPreviewControl: LoomNativeControl {
    var view: NSView { background }
    private let background = TagPreviewBackground(frame: .zero)
    private let separator = SimpleLayer()
    private let preview: TagPreviewMedia
    private var message: TagPreviewMessage?
    private var messageView: HostedRowView?

    init(preview: TagPreviewMedia) {
        self.preview = preview
        background.useSharedAnimationPhase = false
        background.layer?.masksToBounds = true
        background.setAccessibilityRole(.group)
        separator.anchorPoint = .zero
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let message = preview.message(source: element.style.image, width: element.frame.width), self.message !== message else { return }
        let item = message.item
        let frame = CGRect(x: 0, y: TagPreviewMessage.verticalInset, width: item.width, height: item.height)
        let viewClass = item.viewClass() as! HostedRowView.Type
        let chatView: HostedRowView
        if let messageView, messageView.isKind(of: viewClass) {
            chatView = messageView
            chatView.frame = frame
            chatView.set(item: item, animated: animated && self.message?.tag != message.tag)
        } else {
            messageView?.removeFromSuperview()
            chatView = viewClass.init(frame: frame)
            chatView.set(item: item, animated: false)
            background.addSubview(chatView)
            messageView = chatView
        }
        self.message = message
        chatView.updateLayout(size: frame.size, transition: .immediate)
        ChatMessagePreview.updateBackground(chatView, animated: false, rotated: true)
        let presentation = message.presentation
        background.backgroundMode = presentation.bubbled ? presentation.backgroundMode : .color(color: presentation.colors.chatBackground)
        background.setAccessibilityLabel(item.accessibilityLabel ?? L.channelParticipant.previewMessage)
        separator.backgroundColor = presentation.colors.border.cgColor
        separator.frame = CGRect(x: 14, y: message.height - .borderSize, width: max(0, item.width - 28), height: .borderSize)
        background.layer?.addSublayer(separator)
    }
}

private final class TagPreviewBackground: BackgroundView {
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && accessibilityLabel() != nil
    }
}
