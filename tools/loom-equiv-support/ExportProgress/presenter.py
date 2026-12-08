factories = {"chat.export.progress": "chatExportExamples", "export.account.progress": "accountExportExamples"}


def section(source, start, end):
    return source[source.index(start):source.index(end, source.index(start))]


def fixture_sources(repo, source, files, destination):
    destination = destination / "ExportProgress"
    destination.mkdir(parents=True, exist_ok=True)
    manager = (source / "ChatExportManager.swift").read_text()
    controller = (source / "ChatExportController.swift").read_text()
    encryption = (source / "EncryptedExportSupport.swift").read_text()
    library = (source / "ExportProgressLoomLibrary.swift").read_text()
    parts = [
        "import Foundation\nimport LoomCore\n",
        section(manager, "public struct ChatExportMediaProgress", "public func currentExportThemeColors"),
        section(manager, "public struct FullExportChatFailure", "public enum TakeoutSessionResult"),
        section(controller, "func exportString(", "struct MediaTypeDescriptor"),
        section(controller, "func chatExportProgressInfo(", "// MARK: - Export session"),
        section(controller, "func fullExportString(", "public func fullExportRowTitle"),
        section(controller, "func fullExportInfo(", "// MARK: - Session"),
        section(encryption, "func encryptingProgressText(", "final class ExportPasswordBox"),
        section(library, "enum ExportProgressLoomLibrary", "    static func chat(session:") + "}\n",
    ]
    path = destination / "Progress.swift"
    path.write_text("\n".join(parts))
    return [path, source / "Strings+ChatExportUI.swift"]
