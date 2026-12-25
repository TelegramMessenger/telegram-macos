import Foundation

public protocol PlatformBlockCipher: AnyObject {
    func encrypt(_ data: Data, key: Data, vector: Data) -> Data?
    func decrypt(_ data: Data, key: Data, vector: Data) -> Data?
}
