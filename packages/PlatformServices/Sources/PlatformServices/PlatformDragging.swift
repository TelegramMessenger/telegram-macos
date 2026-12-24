import Foundation

public struct PlatformDrop {
    public let source: AnyObject?
    public let sequence: Int
    public let location: CGPoint
    public let allowsCopy: Bool
    public let pasteboard: PlatformPasteboard

    public init(source: AnyObject?, sequence: Int, location: CGPoint, allowsCopy: Bool, pasteboard: PlatformPasteboard) {
        (self.source, self.sequence, self.location) = (source, sequence, location)
        (self.allowsCopy, self.pasteboard) = (allowsCopy, pasteboard)
    }
}

public protocol PlatformDropHandler: AnyObject {
    var dropTypes: [PlatformPasteboardType] { get }
    func accepts(_ drop: PlatformDrop) -> Bool
    func receive(_ drop: PlatformDrop) -> Bool
    func exit()
}
