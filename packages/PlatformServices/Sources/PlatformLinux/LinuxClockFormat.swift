import Foundation
import PlatformServices

public final class LinuxClockFormat {
    private let watch: PlatformObservation?

    public init?(_ environment: [String: String], home: String) {
        guard let settings = LinuxInterfaceSettings(environment, home: home) else { return nil }
        let key = settings.schema.contains("cinnamon") ? "clock-use-24h" : "clock-format"
        watch = settings.follow(key) { value in
            let hours = ["'24h'": "h23", "true": "h23", "'12h'": "h12", "false": "h12"][value] ?? ""
            SystemLanguage.refresh(SystemLanguage(environment: environment, hours: hours))
        }
    }

    deinit { watch?.cancel() }
}
