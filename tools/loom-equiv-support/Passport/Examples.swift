import LoomCore
import LoomTelegram
import PassportFixture

func passport_mainExamples() -> [ScreenExample] {
    mainScenarios.map { scenario in
        ScreenExample(name: scenario) { _ in
            let library = LoomLibraries([LoomTelegramLibraries.passport])
            library.implementSource("passport.state") { _, _, update in
                update(mainFixture(scenario))
                return {}
            }
            return library
        }
    }
}

private func editorExamples(identity: Bool) -> [ScreenExample] {
    (identity ? identityScenarios : addressScenarios).map { scenario in
        ScreenExample(name: scenario, nestedTapImages: [""]) { log in
            let library = LoomLibraries([LoomTelegramLibraries.passport])
            library.implementSource(identity ? "passport.identityState" : "passport.addressState") { _, _, update in
                update(editorFixture(scenario, identity: identity, locale: log.environment.loomLocale, zone: log.environment.loomTimeZone))
                return {}
            }
            return library
        }
    }
}

func passport_addressExamples() -> [ScreenExample] { editorExamples(identity: false) }
func passport_identityExamples() -> [ScreenExample] { editorExamples(identity: true) }
