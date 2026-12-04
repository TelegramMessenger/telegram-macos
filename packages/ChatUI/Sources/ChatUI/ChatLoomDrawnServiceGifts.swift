import Cocoa
import ChatHistoryModel
import HostedRows
import TGUIKit

extension ChatLoomDrawnService {
    static func appendServiceBlock(_ image: CGImage?, origin: CGPoint, frame: CGRect, blur: Bool, tint: @autoclosure () -> NSColor, into result: inout Self) {
        if blur {
            result.layers.append(.blur(frame, tint: tint(), radius: 0, material: materialWindow, mask: image))
        } else if let image {
            let size = image.backingSize
            result.layers.append(.picture(image, CGRect(x: frame.minX + origin.x, y: frame.minY + origin.y,
                                                        width: size.width, height: size.height), flipped: true))
        }
    }

    final class WalletRows {
        private struct Entry {
            weak var item: HostedRowItem?
            weak var view: NSView?
        }

        private var entries: [ObjectIdentifier: Entry] = [:]

        func register(_ view: NSView, item: HostedRowItem) {
            entries = entries.filter { $0.value.item != nil && $0.value.view != nil && $0.value.view !== view }
            entries[ObjectIdentifier(item)] = Entry(item: item, view: view)
        }

        func view(for item: HostedRowItem) -> NSView? {
            guard let entry = entries[ObjectIdentifier(item)], entry.item === item else { return nil }
            return entry.view
        }

        func rows(in history: NSView, visibleOnly: Bool = false) -> [(item: HostedRowItem, view: NSView)] {
            guard let window = history.window else { return [] }
            return entries.values.compactMap { entry in
                guard let item = entry.item, let view = entry.view,
                      view.window === window, view.isDescendant(of: history),
                      !visibleOnly || !view.visibleRect.isEmpty else { return nil }
                return (item, view)
            }
        }
    }

    static let walletRows = WalletRows()

    @available(macOS 10.15, *)
    static func walletTransferEntries(in history: NSView, visibleOnly: Bool = false) -> [(item: ChatHistoryMessageRow, view: ChatWalletTransferView)] {
        walletRows.rows(in: history, visibleOnly: visibleOnly).compactMap { entry in
            guard let item = entry.item as? ChatHistoryMessageRow, let view = entry.view as? ChatWalletTransferView else { return nil }
            return (item, view)
        }
    }
}
