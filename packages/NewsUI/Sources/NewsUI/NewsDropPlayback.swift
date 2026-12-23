import Foundation

struct NewsDropPlayback<Tint: Equatable> {
    struct Request: Equatable {
        let size: CGSize
        let scale: Int
        let tint: Tint
        var heldFrame: Int32?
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

    mutating func update(visible: Bool, frame: Int32? = nil) -> Bool {
        var next = configured
        if !visible {
            guard let current else { return false }
            next?.heldFrame = current.heldFrame ?? frame ?? 0
        }
        guard current != next else { return false }
        current = next
        return true
    }

    mutating func reset() { current = nil }
}
