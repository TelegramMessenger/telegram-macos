import Foundation
import PlatformServices
import HostedRows
import LoomCore
import LoomUI

extension ChatLoomDrawnService {
    @available(macOS 10.15, *)
    final class WalletRows {
        private struct Entry {
            weak var item: HostedRowItem?
            weak var surface: ChatWalletTransferSurface?
        }

        private var entries: [ObjectIdentifier: Entry] = [:]

        func register(_ surface: ChatWalletTransferSurface, item: HostedRowItem) {
            entries = entries.filter { $0.value.item != nil && $0.value.surface != nil && $0.value.surface !== surface }
            entries[ObjectIdentifier(item)] = Entry(item: item, surface: surface)
        }

        func surface(for item: HostedRowItem) -> ChatWalletTransferSurface? {
            guard let entry = entries[ObjectIdentifier(item)], entry.item === item else { return nil }
            return entry.surface
        }

        func rows<Result>(in history: PlatformHost, visibleOnly: Bool = false, transform: ((item: HostedRowItem, surface: ChatWalletTransferSurface)) -> Result?) -> [Result] {
            guard let window = history.hostWindow else { return [] }
            return entries.values.compactMap { entry in
                guard let item = entry.item, let surface = entry.surface else { return nil }
                let view = surface.view
                guard view.window === window, view.isWithin(history),
                      !visibleOnly || !view.visibleRect.isEmpty else { return nil }
                return transform((item, surface))
            }
        }
    }

    @available(macOS 10.15, *)
    static let walletRows = WalletRows()

    @available(macOS 10.15, *)
    static func walletTransferEntries(in history: PlatformHost, visibleOnly: Bool = false) -> [(item: ChatHistoryMessageRow, view: LoomView, surface: ChatWalletTransferSurface)] {
        walletRows.rows(in: history, visibleOnly: visibleOnly) { entry in
            guard let item = entry.item as? ChatHistoryMessageRow else { return nil }
            return (item, entry.surface.view, entry.surface)
        }
    }
}

@available(macOS 10.15, *)
final class ChatLoomWalletTransferControl: LoomSlotView {
    private weak var owner: ChatLoomDrawnRows?
    private let key: Int
    private let card: ChatWalletTransferSurface
    private weak var displayedItem: ChatLoomHistoryServiceItem?

    init?(owner: ChatLoomDrawnRows, key: Int, item: ChatLoomHistoryServiceItem,
          data: ChatServicePayloads.WalletTransferData, size: NSSize) {
        guard let card = ChatWalletTransferSurface(frame: CGRect(origin: .zero, size: size), isIncoming: data.isIncoming) else { return nil }
        self.owner = owner
        self.key = key
        self.card = card
        super.init(card.view)
        card.openTransfer = { [weak owner] decrypt in
            guard let item = owner?.rowItem?(key) as? ChatLoomHistoryServiceItem,
                  let data = item.walletTransferData, !item.chatInteraction.presentation.isSelecting else { return }
            item.openWalletTransfer(decryptComment: decrypt && data.hasEncryptedComment, morphRegion: { [weak owner] in
                guard let current = owner?.rowItem?(key) else { return nil }
                return ChatLoomDrawnService.walletRows.surface(for: current)?.morphRegion
            })
        }
        apply(item, data: data, animated: false)
    }

    override func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        guard let item = owner?.rowItem?(key) as? ChatLoomHistoryServiceItem,
              let data = item.walletTransferData else { return }
        card.updateSize(slot.frame.size)
        apply(item, data: data, animated: animated)
    }

    private func apply(_ item: ChatLoomHistoryServiceItem, data: ChatServicePayloads.WalletTransferData, animated: Bool) {
        card.setSelecting(item.chatInteraction.presentation.isSelecting)
        guard displayedItem !== item else { return }
        displayedItem = item
        ChatLoomDrawnService.walletRows.register(card, item: item)
        card.update(item: item, data: data, animated: animated)
    }
}
