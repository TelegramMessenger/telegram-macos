import Foundation
import IsolatedProcessNative
import PlatformServices

#if !os(macOS)
public enum ProcessIsolatedHelper {
    public static func run(_ helper: IsolatedHelper, prepare: () -> Void = {}, channels: IsolatedChannelHost? = nil, work: @escaping IsolatedHelperHost.Work) -> Never {
        prepare()
        let channel = isolated_process_enter()
        guard channel.failure == 0 else { isolated_process_exit(1) }
        let writer = NSLock()
        let host = IsolatedHelperHost(helper: helper, sendMessage: { message in
            let isSent = writer.withLock { channel.write(message.data) }
            if !isSent { isolated_process_exit(0) }
        }, exit: { isolated_process_exit(1) }, channels: channels, messageWork: { request, isCancelled in work(request, isCancelled).map { IsolatedMessage($0) } })
        var buffer = [UInt8](repeating: 0, count: isolated_process.transferBytes)
        while true {
            let count = Int(isolated_process_read(channel, &buffer, Int64(buffer.count)))
            guard count > 0 else { isolated_process_exit(0) }
            host.receive(Data(buffer[..<count]))
        }
    }
}
#endif
