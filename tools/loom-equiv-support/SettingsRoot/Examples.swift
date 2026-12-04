import LoomCore
import LoomTelegram
import SettingsRootFixture

func settingsRootExamples() -> [ScreenExample] {
    SettingsRootSample.allCases.map { sample in
        let selection = sample.selection()
        var state = selection.state
        var sources: [String: Value] = ["settingsSearch.results": ["items": [], "recent": false]]
        if LoomTelegramLibraries.registry().function("settingsRoot.destination") != nil {
            sources["settingsRoot.destination"] = selection.destination
        }
        if sample == .unknown { state["searching"] = true }
        return ScreenExample(name: sample.rawValue, state: state, functions: sources,
                             events: ["menu": ["account:1"]], presentationFunctions: ["tonFunding.amount"]) { _ in
            let libraries = LoomTelegramLibraries.registry()
            AddTonBalanceLoomLibrary.install(libraries)
            libraries.implementSource("settingsRoot.state") { _, _, update in
                if let value = sample.record(long: FixtureDomain.strings[2], rtl: FixtureDomain.strings[3]) { update(value) }
                return {}
            }
            return libraries
        }
    }
}
