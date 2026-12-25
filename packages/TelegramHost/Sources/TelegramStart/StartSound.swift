import ClientNative
import PlatformServices
#if os(Linux)
import PlatformLinux
#endif

public enum StartSound {
    @discardableResult
    public static func install() -> Bool {
        #if os(Linux)
        return LinuxAudio.install(LinuxNativeSound(
            served: { client_output_served() }, open: { client_output_open($0, $1, $2, $3) }, need: { client_output_need($0) }, put: { client_output_write($0, $1, $2) },
            run: { client_output_run($0, $1) }, flush: { client_output_flush($0) }, gain: { client_output_gain($0, $1) }, speed: { client_output_speed($0, $1) },
            state: { client_output_state($0) }, played: { client_output_played($0) }, close: { client_output_close($0) },
            watch: { client_output_watch($0, $1) }, unwatch: { client_output_unwatch($0) },
            devices: { names in
                let room = names.count
                return client_output_list(&names, room)
            }))
        #else
        return false
        #endif
    }
}
