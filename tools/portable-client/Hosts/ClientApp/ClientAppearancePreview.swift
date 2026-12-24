import Foundation
import LoomCore
import Postbox
import TelegramCore

final class ClientAppearancePreview {
    private static let edge: CGFloat = 12

    private let screen: Screen
    private let cache: ClientRows
    private let bubble: (Screen, CGFloat) -> ClientBubble
    private var known: (name: String, width: CGFloat, height: CGFloat)?

    init(_ app: ClientApp, bubble: @escaping (Screen, CGFloat) -> ClientBubble) throws {
        let cache = ClientRows()
        (self.cache, self.bubble) = (cache, bubble)
        screen = try app.screen("chat.history.list.drawn", libraries: { $0.implement("app.rowData") { cache.value($0.first?.asInt ?? 0) } })
        screen.backdrop = { _, _ in }
        screen.repainted = { [weak self] in self?.known = nil }
    }

    func size(_ element: Element, _ width: CGFloat) -> CGSize? {
        let name = Painter.source(element)
        guard name.hasPrefix("appearance.preview:"), width.isFinite, width > 0 else { return nil }
        if let known, known.name == name, known.width == width { return CGSize(width: width, height: known.height) }
        screen.repaint()
        let zone = Int32(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: 86_400)))
        let entries = settingsPreviewMessages(element.style.embedState).map { message in
            MessageHistoryEntry(message: message.withUpdatedTimestamp(message.timestamp + 86_400 - zone), isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        }
        let bubble = bubble(screen, width)
        let rows = entries.indices.map { index in
            bubble.row(entries[index], previous: index > 0 ? entries[index - 1].message : nil, next: index + 1 < entries.count ? entries[index + 1].message : nil)
        }
        let height = rows.reduce(2 * Self.edge) { $0 + $1.height.rounded(.up) }
        known = (name, width, height)
        screen.show(["rows": .list(rows.map { cache.row($0.key, $0.data, height: $0.height) })])
        return CGSize(width: width, height: height)
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, on parent: Screen?) -> Bool {
        guard name.hasPrefix("appearance.preview:") else { return false }
        screen.parent = parent
        canvas.clipping(rect, Radii()) { inner in
            var inner = inner
            inner.t = Affine.translation(Double(rect.minX), Double(rect.minY + Self.edge)).then(canvas.t)
            screen.frame(CGSize(width: rect.width, height: rect.height - 2 * Self.edge), scale: Screen.scale, time: 0, on: inner)
        }
        return true
    }
}
