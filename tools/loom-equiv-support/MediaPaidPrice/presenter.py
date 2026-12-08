configuration_path = "packages/TelegramContext/Sources/TelegramContext/AppConfigurationValues.swift"
extra_paths = [configuration_path]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library = (source / files[0]).read_text()
    presenter = destination / files[0]
    presenter.write_text("import LoomCore\nimport LoomTelegram\n\n" + library[library.index("enum MediaPaidPriceLoomLibrary"):])
    configuration = destination / "AppConfigurationValues.swift"
    configuration.write_text((repo / configuration_path).read_text().replace("import TelegramCore\n", ""))
    return [presenter, configuration]
