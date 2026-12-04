def between(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


extra_paths = ["packages/SecureIdUtils/Sources/SecureIdUtils"]
ios_paths = ["submodules/TelegramCore/Sources/TelegramEngine/SecureId"]


def fixture_sources(repo, library, files, destination):
    models = repo / "submodules/telegram-ios" / ios_paths[0]
    destination.mkdir(exist_ok=True)
    source = (library / "PassportLoomLibrary.swift").read_text()
    utils = repo / "packages/SecureIdUtils/Sources/SecureIdUtils"
    extensions = (utils / "SecureIdExtensions.swift").read_text()
    parts = ["import Foundation", "import LoomCore", "import Localization"]
    for path in sorted(models.glob("SecureId*Value.swift")):
        if path.stem != "SecureIdValue":
            parts.append(path.read_text().split("\nextension ")[0])
    parts += [
        between((models / "SecureIdDataTypes.swift").read_text(), "public struct SecureIdPersonName", "extension SecureIdFileReference"),
        between((models / "SecureIdValue.swift").read_text(), "public enum SecureIdValueKey", "public struct SecureIdValueAdditionalData"),
        between((models / "SecureIdForm.swift").read_text(), "public enum SecureIdRequestedFormField", "public struct SecureIdForm"),
        (utils / "Strings+SecureIdUtils.swift").read_text().replace("enum L {", "enum SecureIdStrings {"),
        between(extensions, "public extension SecureIdRequestedFormField {", "public extension SecureIdForm"),
        "extension SecureIdValue {",
        between(extensions, "    var addressValue:", "public struct SecureIdDocumentValue").replace("L.secureId.", "SecureIdStrings.secureId."),
        between(source, "private let passportScansLimit", "private func passportMRZ"),
        between(source, "private func passportCountryName", "private func passportRowIconImage"),
        between(source, "private struct PassportFieldRequest", "private final class PassportSession").replace("private ", ""),
        "final class FixtureSession: PassportModels {",
        between(source, "    private func buildMainRecord", "    private func buildEmailRecord").replace("private func buildMainRecord", "func buildMainRecord"),
        between(source, "    private func documentRecord", "    func verifyPassword").replace("private func build", "func build"),
        "func setPasswordError(_ err: PasswordError) {",
        between(source, "                    if case .limitExceeded = err", "                    self.notifyMain()"),
        "}",
        "func setEmailError(_ error: EmailError) {",
        between(source[source.index("    func confirmEmailCode"):], "            guard let self else { return }\n", "            self.notifyMain()").split("\n", 1)[1],
        "}",
        "}",
        between(source, "enum PassportLoomLibrary {", "    static func makeImages"),
        "}",
    ]
    path = destination / "PassportPresenter.swift"
    path.write_text("\n".join(parts))
    return [path, library / "Strings+PassportUI.swift"]
