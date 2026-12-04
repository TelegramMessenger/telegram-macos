import AppKit
import CoreMedia

public protocol InteractionContentViewProtocol : AnyObject {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView?
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable)
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView)
    func videoTimebase(for stableId: AnyHashable) -> CMTimebase?
    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?)

}
