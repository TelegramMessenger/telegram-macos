import Cocoa

public protocol InstantPageItem {
    var frame: CGRect { get set }
    func drawInTile(context: CGContext)
}
