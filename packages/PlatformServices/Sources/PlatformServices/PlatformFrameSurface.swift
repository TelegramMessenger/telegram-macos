import Foundation

public protocol PlatformFrameSurface: AnyObject {
    var width: Int { get }
    var height: Int { get }
    var bytesPerRow: Int { get }
    var bytesPerElement: Int { get }
    var allocationSize: Int { get }
    var planeCount: Int { get }
    var pixelFormat: UInt32 { get }
    var isInUse: Bool { get }
    func copyBytes(offset: Int, count: Int) -> Data?
    func readOnlyBytes(count: Int) -> Data?
    func zeroBytes(offset: Int, count: Int) -> Bool
    func writeBytes(_ data: Data, range: Range<Int>, at offset: Int) -> Bool
    func writeRows(_ data: Data, from sourceOffset: Int, sourceRow: Int, rowBytes: Int, rows: Int, at offset: Int, targetRow: Int) -> Bool
    func planes<Plane>(_ make: (_ width: Int, _ height: Int, _ bytesPerRow: Int, _ bytesPerElement: Int, _ offset: Int) -> Plane) -> [Plane]?
    func removeAllAttachments()
    func tagSRGB()
}
