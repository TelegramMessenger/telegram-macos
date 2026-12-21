import Cocoa

public enum ChatComponentsHooks {
    public static var detachedWindowReservedWidth: (NSWindow?) -> CGFloat = { _ in 0 }
}
