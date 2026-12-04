extra_paths = ["packages/ReportUI/Sources/ReportUI/ComplicatedReportController.swift"]


def section(text, start, *ends):
    first = text.index(start)
    last = min((text.find(end, first + len(start)) for end in ends if end in text[first + len(start):]), default=len(text))
    return text[first:last]


def fixture_sources(repo, source, files, destination):
    destination = destination / "ComplicatedReport"
    destination.mkdir(parents=True, exist_ok=True)
    presenter = destination / files[0]
    body = (source / files[0]).read_text()
    request = section(body, '        libraries.implementSource("report.request")', "        return libraries", "    static func present(")
    codecs = section(body, "    private static func encodePage(", "\n}")
    presenter.write_text(
        "import Cocoa\nimport SwiftSignalKit\nimport LoomCore\nimport LoomTelegram\n\n"
        "enum ReportLoomLibrary {\n"
        "    static func make(context: any AccountContextProtocol, report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>) -> LoomLibraries {\n"
        "        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)\n"
        + request.replace("LoomScreenController.owner(of: origin)", "context.screen(for: origin)")
        + "        return libraries\n    }\n\n"
        + codecs.replace("private static func encodePage(", "static func encodePage(")
        + "\n}\n",
    )
    model = destination / "ComplicatedReport.swift"
    model.write_text(
        "import Foundation\n\n" + section((repo / extra_paths[0]).read_text(), "public struct ComplicatedReport", "public func showComplicatedReport")
    )
    return [presenter, model]
