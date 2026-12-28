import Foundation
import PlatformServices

public final class LinuxClockFormat {
    private let environment: [String: String]
    private let settings: LinuxInterfaceSettings
    private var watch: PlatformObservation?

    public init?(_ environment: [String: String], home: String) {
        guard let settings = LinuxInterfaceSettings(environment, home: home) else { return nil }
        (self.environment, self.settings) = (environment, settings)
        apply()
        watch = settings.follow { [weak self] in self?.apply() }
    }

    deinit { watch?.cancel() }

    private func apply() {
        SystemLanguage.refresh(SystemLanguage(environment: environment, hours: hours()))
    }

    private func hours() -> String {
        switch settings.value(settings.schema.contains("cinnamon") ? "clock-use-24h" : "clock-format") {
        case "'24h'", "true": return "h23"
        case "'12h'", "false": return "h12"
        default: return ""
        }
    }
}
