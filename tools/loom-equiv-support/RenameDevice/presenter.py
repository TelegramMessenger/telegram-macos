extra_paths = ["packages/ApiCredentials/Sources/ApiCredentials/DeviceModel.swift"]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    device = (repo / extra_paths[0]).read_text().splitlines()
    limit = next(line for line in device if line.startswith("    static let deviceModelMaxLength"))
    start = library.index("    static func renameDeviceState(")
    end = library.index("\n    }", start)
    initializer = library[start:end + len("\n    }")]
    destination.mkdir(exist_ok=True)
    output = destination / "RenameDevicePresenter.swift"
    output.write_text("\n".join([
        "import LoomCore",
        "private enum ApiEnvironment {",
        limit,
        "    static var customDeviceModel: String?",
        "}",
        "enum SessionsLoomLibrary {",
        initializer,
        "}",
        "public func renameDeviceFixtureState(_ customName: String?) -> [String: Value] {",
        "    ApiEnvironment.customDeviceModel = customName",
        "    return SessionsLoomLibrary.renameDeviceState()",
        "}",
    ]))
    return [output]
