extra_paths = ["packages/TelegramUtils/Sources/TelegramUtils/ReportReasonValue.swift"]


def fixture_sources(repo, source, files, destination):
    destination = destination / "ReportReason"
    destination.mkdir(parents=True, exist_ok=True)
    presenter = destination / files[0]
    body = (source / files[0]).read_text()
    presenter.write_text(
        "import Cocoa\nimport LoomCore\nimport LoomTelegram\n\n"
        + body[body.index("enum ReportReasonLoomLibrary"):],
    )
    model = destination / "ReportReasonValue.swift"
    model.write_text((repo / extra_paths[0]).read_text().replace("import TelegramCore\n", ""))
    return [presenter, model]
