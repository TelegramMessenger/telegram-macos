import Foundation

struct NewsDropPlayback<Tint: Equatable> {
    struct Request: Equatable {
        let size: CGSize
        let scale: Int
        let tint: Tint
    }

    private var configured: Request?
    private(set) var current: Request?

    mutating func configure(size: CGSize, scale: CGFloat, tint: Tint) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
              scale > 0, let backing = Int(exactly: scale.rounded(.down)) else {
            configured = nil
            return
        }
        configured = Request(size: size, scale: max(1, backing), tint: tint)
    }

    mutating func update(visible: Bool) -> Bool {
        let next = visible ? configured : nil
        guard current != next else { return false }
        current = next
        return true
    }
}
