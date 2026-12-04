def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    swift = path.read_text()

    def section(start, *ends):
        begin = swift.index(start)
        return swift[begin:min(swift.index(end, begin) for end in ends if end in swift[begin:])]

    code = "import Foundation\nimport LoomCore\nimport LoomTelegram\n"
    code += section("struct NewPollScreenConfig", "private final class NewPollSession")
    code += "extension NewPollSession {\n"
    code += section("    func subscribeAttachments(", "    private func setSlotMedia(", "    private func registerVisual(")
    code += "}\n"
    code += section("enum NewPollLoomLibrary {", "        registerTextFilter(in: libraries)", '        libraries.implement("newPoll.formatDeadline")')
    if "        registerTextFilter(in: libraries)" in swift:
        code += "        registerTextFilter(in: libraries)\n"
    code += next(line for line in swift.splitlines() if "return NewPollScreenConfig(" in line) + "\n    }\n"
    if "    static func registerTextFilter(" in swift:
        code += swift[swift.index("    static func registerTextFilter("):]
    else:
        code += "}\n"
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text(code)
    return [result]
