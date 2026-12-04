utils = "packages/TelegramUtils/Sources/TelegramUtils"
configuration = "packages/TelegramContext/Sources/TelegramContext/AppConfigurationValues.swift"
presence = f"{utils}/PresenceStrings.swift"
formatter = f"{utils}/FormatterCache.swift"
strings = f"{utils}/Strings+TelegramUtils.swift"
extra_paths = [configuration, presence, formatter, strings]


def date_sources(repo, destination):
    text = (repo / presence).read_text()
    pieces = [
        text[text.index("public func stringForShortTimestamp("):text.index("public func stringForDuration(")],
        text[text.index("public func stringForFullDate("):text.index("public extension Date {")],
    ]
    output = destination / "PasskeyDateFormatter.swift"
    output.write_text("import Foundation\n\n" + "\n".join(pieces))
    return [output, repo / formatter, repo / strings]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library = (source / files[0]).read_text()
    config = (repo / configuration).read_text()
    output = destination / files[0]
    output.write_text(
        "import Foundation\nimport LoomCore\nimport LoomTelegram\n\n"
        + config[config.index("public extension AppConfiguration {"):config.index("    ///")] + "}\n"
        + library[library.index("enum FrozenAccountLoomLibrary {"):]
    )
    return [output, *date_sources(repo, destination)]
