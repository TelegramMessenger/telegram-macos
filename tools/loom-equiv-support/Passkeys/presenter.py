from pathlib import Path
import runpy


frozen = runpy.run_path(str(Path(__file__).resolve().parents[1] / "FrozenAccount/presenter.py"))
extra_paths = frozen["extra_paths"]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library = (source / files[0]).read_text()
    config = (repo / frozen["configuration"]).read_text()
    start = library.index('        libraries.implementSource("passkeys.initial")')
    end = library.index('        libraries.implementSource("passkeys.create")', start)
    row_start = library.index("static func row(")
    row_end = library.index("\n}\n", row_start)
    output = destination / files[0]
    output.write_text(
        "import Foundation\nimport LoomCore\nimport LoomTelegram\n\n"
        "public struct AppConfiguration {\n    let data: [String: Any]?\n}\n"
        + config[config.index("public extension AppConfiguration {"):config.index("    ///")] + "}\n"
        + "private struct Context {\n    let appConfiguration: AppConfiguration\n}\n"
        + "public enum PasskeysFixtureLibrary {\n"
        + "    public static func make(_ passkeys: [TelegramPasskey], configuration: [String: Any]) -> LoomLibraries {\n"
        + "        let context = Context(appConfiguration: AppConfiguration(data: configuration))\n"
        + "        let libraries = LoomLibraries([LoomTelegramLibraries.passkeys])\n"
        + library[start:end] + "        return libraries\n    }\n"
        + "    public " + library[row_start:row_end] + "\n}\n"
    )
    return [output, *frozen["date_sources"](repo, destination)]
