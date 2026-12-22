import Foundation
import IsolatedProcessNative
import PlatformServices

#if !os(macOS)
public enum ProcessIsolatedHelper {
    private static let readBytes = 64 << 10

    public static func run(_ helper: IsolatedHelper, prepare: () -> Void = {}, work: @escaping IsolatedHelperHost.Work) -> Never {
        prepare()
        let channel = isolated_process_enter()
        guard channel.failure == 0 else { isolated_process_exit(1) }
        let writer = NSLock()
        let host = IsolatedHelperHost(helper: helper, send: { frame in
            let isSent = writer.withLock { isolated_process_write(channel, Array(frame), Int64(frame.count)) == 0 }
            if !isSent { isolated_process_exit(0) }
        }, exit: { isolated_process_exit(1) }, work: work)
        var buffer = [UInt8](repeating: 0, count: readBytes)
        while true {
            let count = Int(isolated_process_read(channel, &buffer, Int64(buffer.count)))
            guard count > 0 else { isolated_process_exit(0) }
            host.receive(Data(buffer[..<count]))
        }
    }
}
#endif
