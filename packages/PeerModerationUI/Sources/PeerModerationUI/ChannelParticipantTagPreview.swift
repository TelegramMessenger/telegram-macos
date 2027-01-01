import AppAnalytics
import Foundation
import HostedRows
import InputDataUI
import PlatformServices
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

final class TagPreviewMedia: LoomBoundLibrary, LoomPageBackend {
    private typealias TagPreviewMessage = (item: HostedRowItem, width: CGFloat, tag: String, presentation: TelegramPresentationTheme)
    static let prefix = "member-tag:"
    private weak var context: (any AccountContextProtocol)?
    private let group: EnginePeer.Id
    private let participant: RenderedChannelParticipant
    private let origin: AnalyticsContext
    private var cachedMessage: TagPreviewMessage?
    private var mountedMessage: TagPreviewMessage?
    private var directPreview: (any HostedRowPreviewMount)?
    private var row: HostedRowView?
    private var viewport = CGRect.zero

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let participant: RenderedChannelParticipant = arguments.native("participant") else { return nil }
        (self.context, self.participant, group) = (context, participant, peerId)
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: participant.peer.id)
            .restricting(peerId: participant.participant.peerId)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let peer = participant.peer._asPeer()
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
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard context?.account === backend.engine.account, case let .setMemberRank(key, user, tag) = write.fields else { return false }
        guard let id = backend.peerId(key), id == group else { call.fail("invalid"); return true }
        call.waiveTimeout()
        backend.whenVisible(id, otherwise: { call.fail("hidden") }) { [weak backend, weak context, participant] in
            guard let backend else { return }
            guard let member = backend.peerId(user), member == participant.peer.id else { return call.fail("invalid") }
            backend.whenVisible(member, otherwise: { call.fail("hidden") }) { [weak backend] in
                guard let backend else { return }
                let rank = tag.isEmpty ? nil : tag
                let request = context?.peerChannelMemberCategoriesContextsManager.updateChatRank(peerId: id, memberId: member, rank: rank, participant: participant)
                    ?? (backend.engine.peers.updateChatRank(peerId: id, userId: member, rank: rank) |> map { _ in () })
                backend.complete(call, request)
            }
        }
        return true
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
        let item = PeerModerationHooks.makeTagPreviewItem(width, context, participant, tag, L.channelParticipant.previewMessage, presentation) { [weak self] in self?.viewport ?? .zero }
        _ = item.makeSize(width, oldWidth: 0)
        cachedMessage = (item, width, tag, presentation)
        return cachedMessage
    }

    private func mount(_ message: TagPreviewMessage) -> (any LoomPageView)? {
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
