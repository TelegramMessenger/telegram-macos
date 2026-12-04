import LoomCore
import RenameDeviceFixture

func renameDeviceExamples() -> [ScreenExample] {
    let models: [(String, String?, String, String?)] = [
        ("no-custom-name", nil, "MacBook Pro", nil),
        ("unknown-system-name", nil, "", nil),
        ("one-character", "A", "MacBook Pro", nil),
        ("custom-name", "Work MacBook", "MacBook Pro", nil),
        ("right-to-left", FixtureDomain.strings[3], "", nil),
        ("cleared-name", "Work MacBook", "MacBook Pro", ""),
        ("long-name", nil, "MacBook Pro", FixtureDomain.strings[2]),
        ("at-utf16-limit", nil, "MacBook Pro", String(repeating: "\u{1F4BB}", count: 16)),
        ("past-utf16-limit", nil, "MacBook Pro", String(repeating: "\u{1F4BB}", count: 16) + "A"),
    ]
    return models.map { label, customName, systemName, editedName in
        ScreenExample(name: label, functions: ["device.systemName": .string(systemName)],
                      events: ["primary": [], "submit": ["name"]], makeInitialState: {
            renameDeviceFixtureState(customName).merging(editedName.map { ["name": .string($0)] } ?? [:]) { _, edited in edited }
        })
    }
}
