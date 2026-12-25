import Darwin
import Darwin.crt_externs
import Foundation
import MachO

public enum MacExtensionServices {
    public static func observe(_ name: Notification.Name, changed: @escaping () -> Void) -> () -> Void {
        let center = DistributedNotificationCenter.default()
        let token = center.addObserver(forName: name, object: nil, queue: nil) { _ in changed() }
        return { center.removeObserver(token) }
    }

    public static func post(_ name: Notification.Name) {
        DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
    }

    public static func loadedExecutableCommands() -> (Data, Int)? {
        guard let header = _NSGetMachExecuteHeader() else { return nil }
        let value = header.pointee
        guard value.magic == MH_MAGIC_64, value.filetype == MH_EXECUTE, value.sizeofcmds <= 1_048_576 else { return nil }
        let headerSize = MemoryLayout<mach_header_64>.size
        let image = Data(bytes: header, count: headerSize + Int(value.sizeofcmds))
        let commands = image.subdata(in: headerSize..<image.count)
        return (commands, Int(value.ncmds))
    }
}
