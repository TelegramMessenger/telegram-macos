import AppAnalytics
import Foundation
import HostedRows
import InputDataUI
import PlatformServices
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

final class TagPreviewMessage {
    let item: HostedRowItem
    let width: CGFloat
    let tag: String
    let presentation: TelegramPresentationTheme

    init(width: CGFloat, context: any AccountContextProtocol, peer: Peer, tag: String, rankType: PeerModerationTagRankType, presentation: TelegramPresentationTheme, viewport: @escaping () -> CGRect) {
        self.width = width
        self.tag = tag
        self.presentation = presentation
        item = PeerModerationHooks.shared.makeTagPreviewItem(width, context, peer, tag, rankType, L.channelParticipant.previewMessage, presentation, viewport)
        _ = item.makeSize(width, oldWidth: 0)
    }
}

final class TagPreviewMedia: LoomBoundLibrary {
    static let prefix = "member-tag:"
    private weak var context: (any AccountContextProtocol)?
    private let peer: Peer
    private let participant: RenderedChannelParticipant
    private let origin: AnalyticsContext
    private var cachedMessage: TagPreviewMessage?
    private var mountedMessage: TagPreviewMessage?
    private var directPreview: (any HostedRowPreviewMount)?
    private var row: HostedRowView?
    private var viewport = CGRect.zero

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let participant: RenderedChannelParticipant = arguments.native("participant") else { return nil }
        (self.context, self.participant, peer) = (context, participant, participant.peer._asPeer())
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: peer.id)
            .restricting(peerId: participant.participant.peerId)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge([
            "memberId": peer.id.loomValue, "initialTag": .string(participant.participant.rank ?? ""),
            "memberName": .string(peer.compactDisplayTitle), "isSelf": .bool(peer.id == context?.peerId),
        ]) { $1 }
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            let sizes = args.compactMap(\.asDouble)
            if command == "previewCanvas", sizes.count == 4 {
                self?.viewport = CGRect(x: sizes[0], y: sizes[1], width: sizes[2], height: sizes[3])
            } else if command == "preview", args.count == 3, sizes.count == 2, let tag = args[0].asString {
                self?.update(tag: tag, size: CGSize(width: sizes[0], height: sizes[1]))
            }
            call.reply(.null)
        }
        screen.media = { [weak self] element, _ in
            guard let self, let message = self.message(source: element.style.image, width: element.frame.width), let view = self.mount(message) else { return nil }
            return LoomViewSlot(view, owner: self)
        }
        screen.mediaMeasure = { [weak self] element, width in
            self?.message(source: element.style.image, width: width).map { CGSize(width: width, height: $0.item.height) }
        }
    }

    func attach(_ screen: LoomScreenController) {
        screen.analyticsContext = origin
        _ = screen.hostObject("peers.memberRankParticipant") { [participant] in Atomic(value: participant) }
    }

    private func message(source: String, width: CGFloat) -> TagPreviewMessage? {
        guard source.hasPrefix(Self.prefix) else { return nil }
        return message(tag: String(source.dropFirst(Self.prefix.count)), width: width)
    }

    private func message(tag: String, width: CGFloat) -> TagPreviewMessage? {
        guard width.isFinite, width > 0, let context else { return nil }
        let presentation = theme
        if let cachedMessage, cachedMessage.tag == tag, cachedMessage.width == width, cachedMessage.presentation === presentation {
            return cachedMessage
        }
        let rankType: PeerModerationTagRankType
        if case .creator = participant.participant { rankType = .owner } else { rankType = participant.participant.adminInfo != nil ? .admin : .none }
        let message = TagPreviewMessage(width: width, context: context, peer: peer, tag: tag, rankType: rankType, presentation: presentation) { [weak self] in self?.viewport ?? .zero }
        cachedMessage = message
        return message
    }

    private func mount(_ message: TagPreviewMessage) -> LoomView? {
        let item = message.item
        let frame = CGRect(x: 0, y: 0, width: item.width, height: item.height)
        directPreview = (item as? HostedRowPreviewItem)?.mountPreview(in: frame)
        row = directPreview == nil && item.hostsRowView ? HostedRowView(frame: frame) : nil
        mountedMessage = message
        return directPreview?.view ?? row?.view
    }

    private func update(tag: String, size: CGSize) {
        guard size.width > 0, size.height > 0, let next = message(tag: tag, width: size.width) else { return }
        let changed = mountedMessage.map { $0.tag != next.tag } ?? false
        mountedMessage = next
        let frame = CGRect(origin: .zero, size: size)
        if let directPreview {
            _ = directPreview.bind(next.item, in: frame, animated: changed)
            directPreview.updateBackground(animated: false, rotated: true)
        } else {
            row?.set(item: next.item, animated: changed)
        }
    }
}
