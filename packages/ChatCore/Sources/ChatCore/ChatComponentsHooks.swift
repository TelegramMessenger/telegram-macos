import Foundation
import PlatformServices

public enum ChatComponentsHooks {
    public static var detachedWindowReservedWidth: (PlatformWindow?) -> CGFloat = { _ in 0 }
}
