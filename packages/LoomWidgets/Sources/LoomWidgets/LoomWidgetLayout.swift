import Foundation
import LoomCore
import LoomUI

public enum LoomWidgetLayout {
    public static let defaultWidth: CGFloat = 600
    private static let sourceLimit = 64
    private static let widthLimit = 4
    private static let lock = NSLock()
    private static var heights: [String: [CGFloat: CGFloat]] = [:]
    private static var order: [String] = []
    private static var widths: [CGFloat] = []

    public static var knownWidths: [CGFloat] {
        lock.lock()
        defer { lock.unlock() }
        return widths.isEmpty ? [defaultWidth] : widths
    }

    public static func cachedHeight(_ source: String, width: CGFloat) -> CGFloat? {
        lock.lock()
        defer { lock.unlock() }
        return heights[source]?[width]
    }

    public static func nearestHeight(_ source: String, width: CGFloat) -> CGFloat? {
        lock.lock()
        defer { lock.unlock() }
        guard let known = heights[source] else { return nil }
        return known.min(by: { abs($0.key - width) < abs($1.key - width) })?.value
    }

    public static func store(_ source: String, width: CGFloat, height: CGFloat) {
        lock.lock()
        defer { lock.unlock() }
        if heights[source] == nil {
            order.append(source)
            if order.count > sourceLimit {
                heights[order.removeFirst()] = nil
            }
        }
        heights[source, default: [:]][width] = height
        remember(width)
    }

    public static func note(width: CGFloat) {
        lock.lock()
        defer { lock.unlock() }
        remember(width)
    }

    private static func remember(_ width: CGFloat) {
        guard widths.last != width else { return }
        if let index = widths.firstIndex(of: width) {
            widths.remove(at: index)
        }
        widths.append(width)
        if widths.count > widthLimit { widths.removeFirst() }
    }

    public static func measure(_ document: Document, source: String, state: [String: Value], width: CGFloat, fixed: CGFloat, theme: LoomTheme, locale: String) -> CGFloat {
        if let cached = cachedHeight(source, width: width) { return cached }
        let session = LoomWidgetSession(document: document, state: state, theme: theme, locale: locale, canRequest: false,
                                        ask: { _ in }, request: { _, complete in complete(.failure(.notAllowed)) })
        let height = session.height(for: width, fixed: fixed)
        store(source, width: width, height: height)
        return height
    }
}
