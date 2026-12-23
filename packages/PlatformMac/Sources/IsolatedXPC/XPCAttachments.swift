import Foundation
import IOSurface
@_exported import IsolatedBulk
import PlatformServices

@objc(TGIsolatedAppXPC) protocol IsolatedAppXPC {
    func receive(_ frame: Data)
    func receive(_ frame: Data, files: [FileHandle], surfaces: [IOSurface])
}

@objc(TGIsolatedHelperXPC) protocol IsolatedHelperXPC {
    func receive(_ frame: Data)
    func receive(_ frame: Data, files: [FileHandle], surfaces: [IOSurface])
    func attach(crashBoard: IOSurface)
    func holdPriority(_ onRelease: @escaping () -> Void)
    func releasePriority()
    func stop()
}

extension IsolatedAttachments {
    static let appInterface = attachable(NSXPCInterface(with: IsolatedAppXPC.self), #selector(IsolatedAppXPC.receive(_:files:surfaces:)))
    static let helperInterface = attachable(NSXPCInterface(with: IsolatedHelperXPC.self), #selector(IsolatedHelperXPC.receive(_:files:surfaces:)))

    private static func attachable(_ interface: NSXPCInterface, _ selector: Selector) -> NSXPCInterface {
        for (index, item) in [FileHandle.self, IOSurface.self].enumerated() {
            interface.setClasses(NSSet(array: [NSArray.self, item]) as! Set<AnyHashable>, for: selector, argumentIndex: index + 1, ofReply: false)
        }
        return interface
    }

    init?(received files: [FileHandle], _ surfaces: [IOSurface]) {
        guard files.count + surfaces.count <= Self.maximumCount else { return nil }
        self.init(files: files, ioSurfaces: surfaces)
    }
}
