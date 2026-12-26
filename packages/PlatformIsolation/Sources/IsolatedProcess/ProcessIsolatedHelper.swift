import Foundation
import IsolatedProcessNative
import PlatformServices

#if !os(macOS)
public enum ProcessIsolatedHelper {
    public static func run(_ helper: IsolatedHelper, prepare: () -> Void = {}, channels: IsolatedChannelHost? = nil, work: @escaping IsolatedHelperHost.Work) -> Never {
        prepare()
        let channel = isolated_process_enter()
        guard channel.failure == 0 else { isolated_process_exit(1) }
        if helper.blamesCrashes, isolated_process_report_crashes(channel) != 0 {
            IsolatedCrashOwner.current = isolated_process_current_request
            IsolatedCrashOwner.adopt = isolated_process_adopt_request
        }
        let writer = NSLock()
        func send(_ head: [UInt8], _ payload: Data) {
            let isSent = writer.withLock { channel.write(head: head, payload) }
            if !isSent { isolated_process_exit(0) }
        }
        let host = IsolatedHelperHost(helper: helper, sendMessage: { send([], $0.data) }, sendReply: send, exit: { isolated_process_exit(1) }, channels: channels, messageWork: { request, isCancelled in
            isolated_process_adopt_request(request.id)
            defer { isolated_process_adopt_request(0) }
            return work(request, isCancelled).map { IsolatedMessage($0) }
        })
        var buffer = [UInt8](repeating: 0, count: isolated_process.transferBytes)
        while true {
            let count = Int(isolated_process_read(channel, &buffer, Int64(buffer.count)))
            guard count > 0 else { isolated_process_exit(0) }
            host.receive(Data(buffer[..<count]))
        }
    }
}
#endif
