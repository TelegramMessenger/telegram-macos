import LoomCore
import LoomTelegram
import ModalAlertFixture

func modalAlertExamples() -> [ScreenExample] {
    let waiting = ScreenExample(name: "waitingForSource", events: ["primary": [], "secondary": []]) { _ in
        let libraries = LoomLibraries([LoomTelegramLibraries.modalAlert])
        libraries.implementSource("modalAlert.state") { _, _, _ in {} }
        return libraries
    }
    return [waiting] + ModalAlertExample.allCases.map { example in
        let record = example.record(long: FixtureDomain.strings[2], rtl: FixtureDomain.strings[3])
        return ScreenExample(name: example.rawValue, functions: ["modalAlert.state": record],
                             events: ["key": ["return"], "cancel": []],
                             observedSlots: ["selected", "finished", "fieldText", "fieldEntities"])
    }
}
