import Foundation
import PlatformServices

public final class WindowsPointer {
    private static let left: Int32 = 0x01
    private static let right: Int32 = 0x02
    private static let others: [Int32] = [0x04, 0x05, 0x06]

    private let cursor: () -> (x: Int, y: Int)?
    private let layout: () -> WindowsDisplayLayout
    private let isPressed: (Int32) -> Bool
    private let buttonsAreSwapped: () -> Bool
    private let lock = NSLock()
    private var lastLocation = CGPoint()

    public init(cursor: @escaping () -> (x: Int, y: Int)?, layout: @escaping () -> WindowsDisplayLayout,
                isPressed: @escaping (Int32) -> Bool, buttonsAreSwapped: @escaping () -> Bool) {
        self.cursor = cursor
        self.layout = layout
        self.isPressed = isPressed
        self.buttonsAreSwapped = buttonsAreSwapped
    }

    public var location: CGPoint {
        let current = cursor().flatMap { layout().location(x: $0.x, y: $0.y) }
        return lock.withLock {
            lastLocation = current ?? lastLocation
            return lastLocation
        }
    }

    public var pressedButtons: Int {
        let main = buttonsAreSwapped() ? [Self.right, Self.left] : [Self.left, Self.right]
        return (main + Self.others).enumerated().reduce(0) { isPressed($1.element) ? $0 | 1 << $1.offset : $0 }
    }
}
