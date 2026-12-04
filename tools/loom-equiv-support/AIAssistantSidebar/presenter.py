import re


model_dir = "packages/LocalAgent/Sources/LocalAgent"
extra_paths = [f"{model_dir}/{name}.swift" for name in [
    "LocalAgentHarnessModels", "LocalAgentAppHooks", "AIAssistantConversations", "Strings+LocalAgent",
]]


def declaration(source, signature):
    start = source.index(signature)
    indent = signature[:len(signature) - len(signature.lstrip())]
    end = re.search(r"^" + indent + r"}$", source[start:], re.MULTILINE)
    return source[start:start + end.end()] + "\n"


def fixture_sources(repo, source, files, destination):
    destination = destination / "AIAssistantSidebar"
    destination.mkdir(parents=True, exist_ok=True)
    library = (source / files[0]).read_text()
    routine_text = (source / "AIRoutineText.swift").read_text()
    model = repo / model_dir
    models = (model / "LocalAgentHarnessModels.swift").read_text()
    conversations = (model / "AIAssistantConversations.swift").read_text()
    hooks = (model / "LocalAgentAppHooks.swift").read_text()
    strings = (model / "Strings+LocalAgent.swift").read_text()
    snapshot = declaration(library, "struct AIAssistantSidebarSnapshot:")
    reload = declaration(library, "    private func reload()")
    update = reload.split("        update { state in\n", 1)[1].split("\n        }\n", 1)[0]
    record = declaration(library, "    func record(")
    text_helpers = []
    if "AIRoutineText." in record:
        for match in re.finditer(r"^    static func (?:time|dateTime|every|chats|event|schedule|title|symbol)\([^\n]+", routine_text, re.MULTILINE):
            text_helpers.append(declaration(routine_text, match.group()))
    drag = declaration(library, "private struct AIAssistantSidebarDrag")
    drag = drag.replace("in view: LoomView", "in view: FixtureDragView").replace("call: LoomCall", "call: FixtureDragCall")
    drop = next(line.strip() for line in library.splitlines() if 'call.send("sectionDrop"' in line)
    presenter = destination / files[0]
    presenter.write_text("\n".join([
        "import Foundation", "import LoomCore", "import Localization",
        declaration(conversations, "public struct AIAssistantConversation:"),
        "extension FixtureStore {",
        *(declaration(conversations, "    public " + signature) for signature in [
            "func conversation(_ id:", "func conversation(agent:", "var pinned: [", "var recents: [",
            "func inProject(", "func search(",
        ]),
        "}", "public enum LocalAgentAppHook {", declaration(hooks, "    public enum Event:"), "}",
        *(declaration(models, "public " + signature).replace("L.localAgent.", "SidebarModelStrings.localAgent.") for signature in [
            "struct LocalAgentTask:", "struct LocalAgentAutomation:", "struct LocalAgentAvatar:",
            "struct LocalAgentCustomAgent:", "struct LocalAgentHook:", "enum LocalAgentRoutine:",
            "struct LocalAgentGroup:",
        ]),
        "enum SidebarModelStrings { enum localAgent {",
        *(line for line in strings.splitlines() if "static " in line and " harnessModels" in line),
        "} }", "enum AIRoutineText {",
        *text_helpers, "}",
        "extension LocalAgentRoutine {", declaration(routine_text, "    var isHook:"), "}",
        snapshot, "extension SidebarFixture {",
        "    func reload(_ state: inout AIAssistantSidebarSnapshot) { let store = chats.store", update, "}",
        declaration(library, "    private func results(") if "    private func results(" in library else "",
        record, "}",
        declaration(library, "private func aiAgentRemovalData(").removeprefix("private "),
        drag, """
public func sidebarDrag(_ section: String, dy: CGFloat, startY: CGFloat?, headers: [String], endY: CGFloat?) -> [String: [Value]] {
    let view = FixtureDragView(headers: headers, endY: endY)
    let frame = CGRect(x: 0, y: 34, width: 300, height: 44)
    var drag = AIAssistantSidebarDrag(section: section, frame: frame, startY: startY)
    let call = FixtureDragCall()
    drag.update(in: view, dy: dy, visible: ["pinned", "agents", "groups"], call: call)
""", drop, "return call.events", "}",
    ]))
    return [presenter, source / "Strings+AIAssistantUI.swift"]
