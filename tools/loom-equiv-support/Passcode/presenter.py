extra_paths = [
    "packages/PasscodeUI/Sources/PasscodeUI/PasscodeControllers.swift",
    "packages/PasscodeUI/Sources/PasscodeUI/PasscodeStrengthEstimate.swift",
]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()

    def registration(name):
        start = library.index(f'        libraries.implement{name}')
        end = library.index("\n        }", start)
        return library[start:end + len("\n        }")]

    measure = registration('Action("passcode.measure"')
    check_new = registration('Action("passcode.checkNew"')
    protection = registration('Source("passcode.walletProtectionEnabled"')
    protection = protection.replace("PasscodeCredentialHooks.shared.walletProtection()", "walletProtection")
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text("\n".join([
        "import LoomCore\nimport LoomTelegram\nimport SwiftSignalKit",
        "struct AppEncryptionParameters { static func defaultKey() -> String { \"fixture-reserved\" } }",
        "struct PasscodeWalletProtection { let enabled: Bool }",
        "func passcodeFixture(_ mode: PasscodeMode, _ protection: Bool?, _ fields: [String: String]) -> LoomLibraries {",
        "    let libraries = LoomLibraries([LoomTelegramLibraries.passcode])",
        "    let walletProtection: Signal<PasscodeWalletProtection?, NoError> = .single(protection.map(PasscodeWalletProtection.init(enabled:)))",
        "    func secret(_ call: LoomCall, _ name: String) -> String { fields[name] ?? \"\" }",
        measure, check_new, protection,
        "    return libraries\n}\n",
    ]))
    return [path, *(repo / file for file in extra_paths), source / "Strings+PasscodeUI.swift"]
