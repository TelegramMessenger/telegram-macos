factories = {"chat.export": "chatExportSettingsExamples", "export.account": "accountExportSettingsExamples"}


def section(source, start, *ends):
    begin = source.index(start)
    end = min((source.find(marker, begin) for marker in ends if marker in source[begin:]), default=len(source))
    return source[begin:end]


def fixture_sources(repo, source, files, destination):
    destination = destination / "ExportSettings"
    destination.mkdir(parents=True, exist_ok=True)
    manager = (source / "ChatExportManager.swift").read_text()
    controller = (source / "ChatExportController.swift").read_text()
    chat = (source / "ChatExportLoomLibrary.swift").read_text()
    account = (source / "FullExportLoomLibrary.swift").read_text()
    chat = section(chat, "enum ChatExportLoomLibrary", "private final class CalendarPopover")
    chat = chat.replace(section(chat, "    static func day(", "    static func implementSettings("), "")
    chat = chat.replace("        let calendar = CalendarPopover()\n", "")
    if '        libraries.implementAction("chatExport.pickDay")' in chat:
        chat = chat.replace(section(chat, '        libraries.implementAction("chatExport.pickDay")',
                                    '        libraries.implementAction("chatExport.start")'), "")
    parts = [
        "import Foundation\nimport LoomCore\nimport LoomTelegram\n",
        section(manager, "public struct ChatExportMediaTypes", "public struct ChatExportMediaProgress"),
        section(manager, "public enum ExportFormat", "public struct FullExportChatFailure"),
        section(controller, "func exportString(", "struct MediaTypeDescriptor", "private let unlimitedSizeLimit"),
        section(controller, "struct MediaTypeDescriptor", "func rangeDateTitle(", "// MARK: - Progress helpers"),
        chat,
        section(account, "enum FullExportLoomLibrary"),
        """
public func exportSettingsState(account: Bool, path: String?) -> [String: Value] {
    var state = account ? FullExportLoomLibrary.initialState() : ChatExportLoomLibrary.initialState()
    state["folder"] = ChatExportLoomLibrary.folder(path)
    return state
}

public func exportSettingsLibrary(account: Bool, context: ExportFixtureContext) -> LoomLibraries {
    account ? FullExportLoomLibrary.make(context: context) : ChatExportLoomLibrary.make(context: context, peerId: 1, peerTitle: "Fixture")
}
""",
    ]
    path = destination / "ExportSettings.swift"
    path.write_text("\n".join(parts))
    return [path, source / "Strings+ChatExportUI.swift"]
