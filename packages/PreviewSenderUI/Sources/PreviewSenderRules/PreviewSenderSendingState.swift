import Foundation

public struct PreviewSenderSendingState: Equatable {
    public enum Mode: String {
        case media, file, archive
    }

    public var mode: Mode
    public var isCollage: Bool
    public var captionAbove = false
    public var photoLimit: CGFloat = 0
    public private(set) var payAmount: Int64?
    private var hidesAll = false
    private var hidden: [URL: Bool] = [:]

    public init(mode: Mode, isCollage: Bool = false) {
        (self.mode, self.isCollage) = (mode, isCollage)
    }

    public var takesSpoilers: Bool { mode == .media && payAmount == nil }

    public func isSpoiler(_ url: URL) -> Bool { takesSpoilers && (hidden[url] ?? hidesAll) }

    public func spoilers(_ urls: [URL], count: Int, hide: Bool?, canHide: (Int) -> Bool) -> [Bool] {
        guard takesSpoilers, urls.count == count else { return [] }
        return urls.indices.map { canHide($0) && (hide ?? isSpoiler(urls[$0])) }
    }

    public mutating func setSpoiler(_ hide: Bool, for url: URL) { hidden[url] = hide }

    public mutating func setSpoilers(_ hide: Bool) { (hidesAll, hidden) = (hide, [:]) }

    public mutating func setPrice(_ amount: Int64?) {
        payAmount = amount
        setSpoilers(false)
    }

    public mutating func moveSpoiler(from old: URL, to new: URL) { hidden[new] = hidden.removeValue(forKey: old) }

    public mutating func keepSpoilers(of urls: [URL]) { hidden = hidden.filter { urls.contains($0.key) } }
}

public enum PreviewSenderAttachmentKind {
    case media, music, alone, sticker

    public static func canCollage<Kinds: Sequence>(_ kinds: Kinds) -> Bool where Kinds.Element == Self {
        var count = 0, music = 0, hasAlone = false
        for kind in kinds {
            if kind == .sticker { return false }
            count += 1
            if kind == .music { music += 1 }
            if kind == .alone { hasAlone = true }
        }
        return music > 0 ? music == count : count > 0 && !hasAlone
    }
}
