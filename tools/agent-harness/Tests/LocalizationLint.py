import json
import pathlib
import re
import sys

BRANDS = set("Dictator|Mac|Telegram|ChatGPT|Claude|Claude Code|Gmail|Whisper|MCP|Hermes|Blender|macOS|Airtable|Atlassian|Bluesky|Cloudflare|Discord|Figma|Fly.io|GitHub|Google Calendar|Hugging Face|Intercom|LibreOffice|Linear|Mastodon|Notion|PayPal|Railway|Reddit|Render|Sentry|Stripe|Supabase|Todoist|Vercel|Webflow|X|Xcode|Y Combinator|YouTube|OpenRouter|Claude (Anthropic)|Grok (xAI)|Ollama Cloud|tinyasr|CPU|CPUs".split("|"))
UI_CALLS = set("Text button Button Label Toggle Picker LabeledContent FormNote SettingRow NSMenuItem MenuBarExtra TextField SecureField TextEditor ProgressView GroupBox Section alert confirmationDialog help accessibilityLabel accessibilityHint accessibilityValue setAccessibilityLabel setAccessibilityHelp setAccessibilityValue addButton titleLabelWithString labelWithString wrappingLabelWithString".split())
UI_PARAMETERS = set("title label subtitle caption labelWithString wrappingLabelWithString placeholder withTitle accessibilityDescription messageText informativeText toolTip placeholderString".split())
UI_PROPERTIES = UI_PARAMETERS | {"stringValue", "accessibilityLabel", "accessibilityHint", "body"}
LOOKUPS = {"tr", "message", "string", "diagnostic"}


def strings(source):
    index = 0
    while index < len(source):
        if source.startswith("//", index):
            end = source.find("\n", index)
            index = len(source) if end < 0 else end
        elif source.startswith("/*", index):
            depth = 1
            index += 2
            while index < len(source) and depth:
                if source.startswith("/*", index):
                    depth += 1
                    index += 2
                elif source.startswith("*/", index):
                    depth -= 1
                    index += 2
                else:
                    index += 1
        elif source[index] == '"' or re.match(r'#+"', source[index:]):
            start = index
            hashes = ""
            while source[index] == "#":
                hashes += "#"
                index += 1
            quote = '"""' if source.startswith('"""', index) else '"'
            index += len(quote)
            body = index
            while index < len(source):
                if source.startswith(quote + hashes, index):
                    end = index + len(quote) + len(hashes)
                    yield start, end, source[body:index], hashes
                    index = end
                    break
                if source.startswith("\\" + hashes + "(", index):
                    index = interpolation_end(source, index + len(hashes) + 2)
                elif source.startswith("\\" + hashes, index):
                    index += 2 + len(hashes)
                else:
                    index += 1
        else:
            index += 1


def interpolation_end(source, index):
    depth = 1
    while index < len(source) and depth:
        if source[index] == '"' or re.match(r'#+"', source[index:]):
            literal = next(strings(source[index:]), None)
            if literal:
                index += literal[1]
                continue
        if source[index] == "(":
            depth += 1
        elif source[index] == ")":
            depth -= 1
        index += 1
    return index


def template(value, hashes=""):
    output = ""
    arguments = []
    index = 0
    marker = "\\" + hashes + "("
    while index < len(value):
        if value.startswith(marker, index):
            begin = index + len(marker)
            end = interpolation_end(value, begin)
            arguments.append(value[begin:end - 1])
            output += "%" + str(len(arguments)) + "$@"
            index = end
        else:
            output += "%%" if value[index] == "%" and marker in value else value[index]
            index += 1
    if not hashes:
        output = output.replace("\\n", "\n").replace('\\"', '"').replace("\\t", "\t")
        output = re.sub(r"\\u\{([0-9a-fA-F]+)\}", lambda match: chr(int(match[1], 16)), output)
    return output, arguments


def enclosing_ui(prefix, app=False):
    stack = []
    previous = ""
    for token in re.findall(r"[A-Za-z_][A-Za-z_0-9]*|[()\[\]{},:?]", prefix):
        if token == "(":
            stack.append([previous, 0, None])
        elif token in "[{":
            stack.append(["", 0, None])
        elif token in ")]}":
            if stack:
                stack.pop()
        elif token == "," and stack:
            stack[-1][1] += 1
            stack[-1][2] = None
        elif token == ":" and stack and stack[-1][2] is None and previous != "?":
            stack[-1][2] = previous
        previous = token
    if stack and app:
        name, argument, label = stack[-1]
        if label is None and ((name == "header" and argument < 2) or (name in {"caption", "note", "error"} and argument == 1)):
            return True
    if stack and stack[-1][0] in {"MacConfirmation", "ToolProgressUpdate", "notify", "notice", "notification"} and stack[-1][2] in {"title", "text", "body"}:
        return True
    if stack and stack[-1][0] == "DispatchQueue":
        return False
    return bool(stack and ((stack[-1][0] in UI_CALLS and stack[-1][1] == 0 and stack[-1][2] in [None, "verbatim"]) or stack[-1][2] in UI_PARAMETERS))


def diagnostic_ranges(code, file):
    methods = {
        "ResponsesBridge.swift": r"func\s+errorMessage\(",
        "LLMProviders.swift": r"func\s+explain\(",
        "MacMCP.swift": r"func\s+(?:explain|installHint)\(",
        "MacScripts.swift": r"var\s+description\s*:",
        "ActionBroker.swift": r"var\s+description\s*:",
        "ClaudeCode.swift": r"func\s+describe\(",
    }
    pattern = methods.get(pathlib.Path(file).name)
    if not pattern:
        return []
    ranges = []
    for match in re.finditer(pattern, code):
        start = code.find("{", match.end())
        if start < 0:
            continue
        depth = 1
        end = start + 1
        while end < len(code) and depth:
            depth += (code[end] == "{") - (code[end] == "}")
            end += 1
        ranges.append((start, end))
    return ranges


def lint(source, file, catalogue, inherited=False):
    violations = []
    literals = list(strings(source))
    masked = list(source)
    for start, end, value, hashes in literals:
        masked[start:end] = " " * (end - start)
    code = "".join(masked)
    code = re.sub(r"//[^\n]*|/\*[\s\S]*?\*/", lambda match: " " * len(match[0]), code)
    ranges = diagnostic_ranges(code, file)
    for start, end, value, hashes in literals:
        before = code[:start]
        line = source.count("\n", 0, start) + 1
        prefix = before[-250:]
        direct = re.search(r"([A-Za-z_][A-Za-z_0-9]*)\s*\(\s*$", prefix)
        parameter = re.search(r"\b([A-Za-z_][A-Za-z_0-9]*)\s*:\s*$", prefix)
        if parameter and parameter[1] == "label" and re.search(r"DispatchQueue\s*\(\s*label:\s*$", prefix):
            parameter = None
        assignment = re.search(r"\.([A-Za-z_][A-Za-z_0-9]*)\s*=\s*[^;\n]*$", prefix)
        lookup = direct and direct[1] in LOOKUPS and re.search(r"(?:CoreL10n|L10n)\s*\.\s*" + direct[1] + r"\s*\(\s*$", prefix)
        visible = inherited or enclosing_ui(prefix, app="AgentHarnessApp" in file) or bool(direct and direct[1] in UI_CALLS) or bool(parameter and parameter[1] in UI_PARAMETERS) or bool(assignment and assignment[1] in UI_PROPERTIES)
        english, arguments = template(value, hashes)
        if re.search(r"(?:==|!=)\s*$", prefix):
            continue
        if direct and direct[1] == "DispatchQueue":
            visible = False
        if "AgentHarnessApp" in file and re.search(r"\b(?:caption|note)\([^,()]+,\s*$", prefix):
            visible = True
        if direct and direct[1] == "text" and "AgentHarnessApp" in file and re.search(r"\.text\s*\(\s*$", prefix):
            visible = True
        if lookup:
            if direct[1] == "diagnostic" and re.search(r"[A-Za-z]", english) and english not in catalogue:
                violations.append(f"{file}:{line}: diagnostic has no translation: {english}")
            continue
        if parameter and parameter[1] == "string" and "AgentHarnessApp" in file and not re.search(r"\bURL\s*\(\s*string:\s*$", prefix):
            visible = True
        factory = re.search(r"\b(?:failVerifying|installFailed)\([^()\n]*,?\s*$", prefix)
        if factory and "HarnessCore" in file and re.search(r"[A-Za-z]", english) and english not in catalogue:
            violations.append(f"{file}:{line}: failure has no display translation: {english}")
        if re.search(r"\breturn\s*$", prefix) and any(a <= start < b for a, b in ranges) and re.search(r"[A-Za-z]", english) and english not in catalogue:
            violations.append(f"{file}:{line}: diagnostic return has no display translation: {english}")
        if "AgentHarnessApp" in file and english == "%1$@" and arguments == ["error"] and not re.search(r"(?:log|print)\s*\(", prefix) and "DictationRouteHandler.swift" not in file:
            violations.append(f"{file}:{line}: use HarnessMessage.text(error) for displayed errors")
        if visible:
            prose = re.sub(r"%\d+\$@", "", english)
            if re.search(r"[A-Za-z]", prose) and english.strip(" ,.:;!") not in BRANDS:
                violations.append(f"{file}:{line}: UI literal: {english}")
            for argument in arguments:
                violations.extend(lint(argument, file + f":{line}", catalogue, inherited=True))
        if direct and direct[1] in {"HarnessFailure", "invalidArgument", "provisioning", "virtualMachine", "download", "failed"} and "HarnessCore" in file and re.search(r"[A-Za-z]", english) and english not in catalogue:
            if not english.startswith("usage:") and not any(part in file for part in ["/Evals.swift", "/Dictation/DictationRoutes.swift"]):
                violations.append(f"{file}:{line}: failure has no display translation: {english}")
    return violations


def run(package):
    catalogue = set()
    for module in ["AgentHarnessApp", "HarnessCore"]:
        source = (package / "Sources" / module / "Resources/en.lproj/Localizable.strings").read_text()
        for match in re.finditer(r'^"(?:\\.|[^"\\])*"\s*=\s*("(?:\\.|[^"\\])*");', source, re.M):
            catalogue.add(json.loads(match[1]))
    violations = []
    for module in ["AgentHarnessApp", "HarnessCore"]:
        for file in sorted((package / "Sources" / module).rglob("*.swift")):
            source = file.read_text()
            violations.extend(lint(source, str(file.relative_to(package)), catalogue))
            if module == "HarnessCore":
                for match in re.finditer(r'report "plugin [^\n:"]+: ([^"\n]+)"', source):
                    text = match[1]
                    if text.startswith("$(") or text.startswith("node $(node --version") or "PluginInstallProgress.marker" in text:
                        continue
                    text = re.sub(r"\$\([^)]*\)|\$[A-Za-z_0-9]+", "%1$@", text)
                    if re.search(r"[A-Za-z]", re.sub(r"%\d+\$@", "", text)) and text not in catalogue:
                        violations.append(f"{file.name}: installer progress has no translation: {text}")
    return violations


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--self-test":
        samples = ['entries.header("Heading", "Subtitle")', 'notice(title: L10n.tr("title"), body: "New notice")', 'entries.caption("id", "AI accounts")', 'SettingsField(placeholder: saved ? L10n.tr("key") : "API key")', '.text("by CPU")', 'alert.messageText = flag ? "Hello" : "Bye"', 'NSMenuItem(title: flag ? "Hello" : "Bye")', 'Text(flag ? "Hello" : "Bye")', 'NSTextField(labelWithString: "Name")', 'Text("Hello")', 'Button(#"Continue"#) {}', 'Label("""Long title""", systemImage: "star")', 'view.toolTip = "Help"', 'Text("\\(ok ? "Ready" : "Wait")")', 'field.setAccessibilityLabel("Name")']
        assert all(lint(sample, "Sources/AgentHarnessApp/Test.swift", set()) for sample in samples)
        assert not lint('Text(L10n.tr("greeting"))', "Sources/AgentHarnessApp/Test.swift", set())
        assert not lint('// Text("Example")\nlet prompt = "Text(\\"Example\\")"', "Sources/HarnessCore/Test.swift", set())
        print("Localization lint self-tests passed")
    else:
        failures = run(pathlib.Path(sys.argv[1]).resolve())
        print("\n".join(failures) if failures else "Localization lint passed")
        sys.exit(bool(failures))
