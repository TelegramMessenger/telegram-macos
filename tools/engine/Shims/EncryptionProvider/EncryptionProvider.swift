import Foundation

public protocol EncryptionProvider: AnyObject {
}

public final class PortableEncryptionProvider: NSObject, EncryptionProvider {
    public override init() {
        super.init()
    }
}
