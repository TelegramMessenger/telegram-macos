factories = {"settings.twostep.entry": "twostepEntryExamples"}


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / files[0]).read_text()
    configuration = (source / files[1]).read_text().replace("import TelegramCore\n", "")
    start = swift.index("final class TwoStepSession")
    end = swift.index("    private static func secret(")
    models = swift[start:end].replace("    private static func update(", "    static func update(")
    check = swift.split('requests.set("check",', 1)[1].split("}, error:", 1)[0]
    reply = check.split("call.send(event, [", 1)[1].split("])\n", 1)[0]
    models += "    static func checkedReply(_ settings: TwoStepVerificationSettings, _ pendingEmail: TwoStepVerificationPendingEmail?) -> Value {\n"
    models += "        " + reply + "\n    }\n}\n"
    path = destination / "TwoStepPresenter.swift"
    path.write_text("import LoomCore\n" + configuration + models)
    return [path]
