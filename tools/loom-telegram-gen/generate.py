import argparse
import collections
import json
import pathlib
import sys
from dataclasses import dataclass

from classification import classify
from surface import BINDINGS, MODELS, views
from write_gen import bind_writes, write_bindings, write_declarations, write_host, write_inventory, write_manifest_functions
from writes import excluded_reasons


SWIFT_KINDS = {
    "String": "string", "Bool": "bool", "Int": "integer", "Int32": "int32", "Int64": "int64",
    "EnginePeer.Id": "peerId", "PeerId": "peerId", "EngineMessage.Id": "messageId", "MessageId": "messageId",
    "EngineMedia.Id": "mediaId", "[String]": "strings", "[Int64]": "int64s",
    "[EnginePeer.Id]": "peerIds", "[PeerId]": "peerIds", "[EngineMessage.Id]": "messageIds",
    "[MessageId]": "messageIds", "EngineChatList.Group": "chatFolder",
    "ArchivedStickerPacksNamespace": "stickerNamespace", "StickerPackReference": "packName",
    "SearchStickersScope": "stickerScope", "EmojiSearchCategories.Kind": "emojiCategoryKind",
}
GETTERS = {
    "chatFolder": ("string", "chatGroup"), "stickerNamespace": ("string", "archivedNamespace"),
    "packNamespace": ("string", "packNamespace"), "packName": ("string", "StickerPackReference.name"),
    "stickerScope": ("string", "stickerScope"), "count": ("integer", ""), "count32": ("int32", ""),
    "offset": ("int32", ""), "tzOffset": ("int32", ""),
    "peerId": ("peerId", "peerID"), "messageId": ("messageId", "messageID"), "mediaId": ("mediaId", "mediaID"),
    "peerIds": ("peerIds", "peerID"), "messageIds": ("messageIds", "messageID"),
    "globalOrPeer": ("peerId", "searchLocation"), "nonemptyMessageIds": ("messageIds", "messageID"),
    "dayDate": ("dayDate", ""), "cursor": ("string", ""),
    "messageCursor": ("messageCursor", ""), "chatCursor": ("chatCursor", ""),
    "mediaFilter": ("string", ""), "searchFilter": ("string", ""), "searchScope": ("string", ""),
    "chatFilter": ("string", ""), "memberFilter": ("string", ""), "callScope": ("string", ""),
    "emojiCategoryKind": ("string", "emojiCategoryKind"), "giftFilter": ("string", ""),
    "giftSort": ("string", ""), "reactionKey": ("string", ""), "messageLink": ("messageLink", ""),
    "eventFilter": ("string", ""), "callEventScope": ("string", ""), "translationTone": ("string", ""),
    "windowDirection": ("string", ""), "analyticsMaxMessages": ("integer", ""),
    "topWordsLimit": ("integer", ""), "contextWindow": ("integer", ""), "threadDepth": ("integer", ""),
    "starsDirection": ("string", ""), "starsCount": ("integer", ""),
}
VALIDATORS = {
    "globalOrPeer": "peerId", "count32": "count", "nonemptyMessageIds": "nonemptyMessageIds",
}
FREQUENCIES = {
    "live": "Live updates.",
    "progressive": "Progressive results.",
    "once": "One result.",
    "sync": "One local result.",
}


@dataclass
class Parameter:
    name: str
    kind: str
    default: str
    nullable: bool

    @property
    def omittable(self):
        return bool(self.default)

    def swift(self):
        flags = ", omittable: true" if self.omittable else ""
        flags += ", nullable: true" if self.nullable else ""
        return f".init({quoted(self.name)}, .{VALIDATORS.get(self.kind, self.kind)}{flags})"

    def argument(self, index):
        getter, conversion = GETTERS.get(self.kind, (self.kind, ""))
        call = f"arguments.{getter}({index})"
        if self.kind == "globalOrPeer":
            return f"{conversion}({call})"
        if self.kind in ("peerIds", "messageIds", "nonemptyMessageIds"):
            call += f"?.map({conversion})"
        elif conversion:
            call += f".map({conversion})"
        if self.default and self.default != "nil":
            return f"{call} ?? {self.default}"
        return call if self.nullable else f"({call})!"


@dataclass
class Endpoint:
    binding: object
    method: dict
    parameters: list
    call: str
    output: str

    @property
    def case(self):
        section, name = self.binding.name.split(".")
        return section + name[0].upper() + name[1:]

    @property
    def summary(self):
        frequency = FREQUENCIES[self.binding.mode]
        result = self.binding.result or self.method.get("signalValue", self.method.get("result", "Value"))
        return f"{frequency} {result}. Permission {self.binding.permission}. {self.binding.description}".rstrip()


def quoted(value):
    return json.dumps(value, ensure_ascii=False)


def converter(swift_type, value="value"):
    if swift_type.endswith("?"):
        return f"projectOptional({value}) {{ {converter(swift_type[:-1], '$0')} }}"
    if swift_type.startswith("[") and swift_type.endswith("]") and ":" not in swift_type:
        return f"projectList({value}) {{ {converter(swift_type[1:-1], '$0')} }}"
    return f"project({value})"


def parse_parameter(argument, override):
    label = argument["name"]
    if override is None:
        swift_type = argument["type"]
        nullable = swift_type.endswith("?")
        kind = SWIFT_KINDS[swift_type.rstrip("?")]
        if kind in ("int32", "integer") and label in ("limit", "count"):
            kind = "count32" if kind == "int32" else "count"
        defaults = {"[.installed, .remote]": "[.installed, .remote]", ".stickers": ".stickers"}
        default = argument.get("defaultValue", "")
        default = defaults.get(default, default)
    else:
        spec, _, default = override.partition("=")
        if ":" in spec:
            label, spec = spec.split(":")
        nullable = spec.endswith("?") or spec == "globalOrPeer"
        kind = spec.rstrip("?")
        if kind == "globalOrPeer":
            label = "peerId"
    return Parameter(label, kind, default, nullable)


def endpoint(binding, method=None):
    if binding.mode not in FREQUENCIES:
        raise ValueError(f"{binding.name} has invalid mode: {binding.mode}")
    method = method or {}
    parameters = []
    call_arguments = {}
    if method:
        arguments = method["arguments"]
        unknown = binding.arguments.keys() - {argument["name"] for argument in arguments}
        if unknown:
            raise ValueError(f"{binding.name} has stale argument overrides: {sorted(unknown)}")
        if binding.mode == "sync" and "signalValue" in method or binding.mode != "sync" and "signalValue" not in method:
            raise ValueError(f"{binding.name} has unexpected result: {method['signature']}")
    else:
        arguments = [{"name": name} for name in binding.arguments]
    if binding.signature is not None:
        for name, override in binding.signature.items():
            parameter = parse_parameter({"name": name}, override)
            value = parameter.argument(len(parameters))
            parameters.append(parameter)
            call_arguments[name] = value
    else:
        for arg in arguments:
            name = arg["name"]
            override = binding.arguments.get(name)
            if override and override.startswith("="):
                value = override[1:]
            else:
                parameter = parse_parameter(arg, override)
                value = parameter.argument(len(parameters))
                parameters.append(parameter)
            call_arguments[name] = value
    optional_found = False
    for parameter in parameters:
        if optional_found and not parameter.omittable:
            raise ValueError(f"{binding.name} has a required argument after an omittable argument")
        optional_found |= parameter.omittable
    if binding.call:
        call = binding.call.format(**call_arguments)
    else:
        owner = method["owner"].split(".")[-1]
        member = owner[0].lower() + owner[1:]
        args = [("" if arg["label"] == "_" else arg["label"] + ": ") + call_arguments[arg["name"]] for arg in arguments]
        call = f"engine.{member}.{method['name']}({', '.join(args)})"
    output = binding.output or converter(binding.result or method.get("signalValue", method.get("result", "")))
    return Endpoint(binding, method, parameters, call, output)


def scan_bindings(methods):
    found = {}
    for section, bindings in BINDINGS.items():
        for name, binding in bindings.items():
            candidates = [method for method in methods if method["owner"] == f"TelegramEngine.{section}" and method["name"] == name
                          and (not binding.selector or any(arg["name"] == binding.selector for arg in method["arguments"]))]
            if len(candidates) != 1:
                raise ValueError(f"{section}.{name} selected {len(candidates)} methods")
            method = candidates[0]
            found[(method["file"], method["line"])] = endpoint(binding, method)
    endpoints = sorted([*found.values(), *(endpoint(binding) for binding in views())], key=lambda item: item.binding.name)
    if len({item.binding.name for item in endpoints}) != len(endpoints) or len({item.case for item in endpoints}) != len(endpoints):
        raise ValueError("duplicate Loom source")
    return found, endpoints


def declarations(endpoints):
    lines = ["public enum TelegramReadSource: String, CaseIterable {"]
    lines += [f"    case {item.case} = {quoted('telegram.' + item.binding.name)}" for item in endpoints]
    properties = [
        ("permission", "TelegramReadPermission", lambda item: f".init(rawValue: {quoted(item.binding.permission)})"),
        ("delivery", "TelegramReadDelivery", lambda item: "." + item.binding.mode),
        ("parameters", "[TelegramReadParameter]", lambda item: "[" + ", ".join(p.swift() for p in item.parameters) + "]"),
        ("resultType", "String", lambda item: quoted(item.binding.result or item.method.get("signalValue", item.method.get("result", "Value")))),
    ]
    for name, swift_type, expression in properties:
        groups = collections.defaultdict(list)
        for item in endpoints:
            groups[expression(item)].append("." + item.case)
        lines += ["", f"    public var {name}: {swift_type} {{", "        switch self {"]
        for result, cases in groups.items():
            lines += [f"        case {', '.join(cases)}: return {result}"]
        lines += ["        }", "    }"]
    lines += ["", "    public var summary: String {", "        let frequency: String", "        switch delivery {"]
    for mode, frequency in FREQUENCIES.items():
        lines.append(f"        case .{mode}: frequency = {quoted(frequency)}")
    lines += ["        }", '        return "\\(frequency) \\(resultType). Permission \\(permission.rawValue)." + (Self.descriptions[self].map { " " + $0 } ?? "")', "    }"]
    lines += ["", "    public static let descriptions: [Self: String] = ["]
    lines += [f"        .{item.case}: {quoted(item.binding.description)}," for item in endpoints if item.binding.description] or ["        :"]
    lines.append("    ]")
    return "\n".join([*lines, "}", ""])


def host(endpoints):
    lines = ["import LoomCore", "import LoomTelegramAPI", "import SwiftSignalKit", "import TelegramCore",
             "", "extension LoomTelegramEngineReadBackend {",
             "    func startEngine(_ source: TelegramReadSource, arguments: TelegramReadArguments, visibility: LoomTelegramReadVisibility,",
             "                     emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {",
             "        func bind<T, E>(_ signal: Signal<T, E>, _ transform: @escaping (T) -> Value) -> () -> Void {",
             "            observe(signal |> map(transform), once: source.delivery == .once, emit: emit, complete: complete)",
             "        }",
             "        func bind<E>(_ signal: Signal<Value, E>) -> () -> Void {",
             "            observe(signal, once: source.delivery == .once, emit: emit, complete: complete)",
             "        }",
             "        switch source {"]
    for item in endpoints:
        case = f"        case .{item.case}:"
        if item.binding.mode == "sync":
            lines += [case, f"            let value = {item.call}", f"            emit({item.output})", "            complete()", "            return {}"]
        else:
            projection = {"value": ")", "project(value)": ", project)"}.get(item.output, f") {{ value in {item.output} }}")
            lines.append(f"{case} return bind({item.call}{projection}")
    return "\n".join([*lines, "        }", "    }", "}", ""])


def model_projections():
    def field_expression(path):
        path, optional = (path[:-1], True) if path.endswith("?") else (path, False)
        path, array = (path[:-2], True) if path.endswith("[]") else (path, False)
        inner = "projectList($0, project)" if array else "project($0)"
        access = f"value.{path}"
        return (f"projectOptional({access}) {{ {inner} }}" if optional else
                f"projectList({access}, project)" if array else f"project({access})")

    lines = ["import LoomCore", "import TelegramCore", ""]
    for name, fields in MODELS.items():
        signature = f"func project(_ value: {name}) -> Value {{"
        rows = []
        for key, path in fields.items():
            field = f"{quoted(key)}: {field_expression(path)}"
            if rows and len(rows[-1]) + len(field) <= 116:
                rows[-1] += ", " + field
            else:
                rows.append(field)
        if len(rows) == 1 and len(signature) + len(rows[0]) <= 134:
            lines.append(f"{signature} [{rows[0]}] }}")
        else:
            lines += [signature, "    [" + ",\n     ".join(rows) + "]", "}"]
        lines.append("")
    return "\n".join(lines)


def example_for(item):
    sample_args = {
        "peerId": '"peer:2:42"', "botId": '"peer:0:500"',
        "fromPeerId": '"peer:2:42"', "toPeerId": '"peer:0:9"',
        "messageId": '"message:2:42:0:7"', "rootMessageId": '"message:2:42:0:7"',
        "anchorId": '"message:2:42:0:7"', "query": '"release"', "hashtag": '"#loom"',
        "date": '"2026-11-23"', "from": "1795305600", "to": "1795391999",
        "folderId": "2", "threadId": '"99"', "toLang": '"en"', "username": '"loom_releases"',
        "name": '"loom_releases"', "link": '"https://t.me/design_loom/7"',
        "slug": '"PlushPepe-1"', "count": "20", "limit": "20",
        "messageIds": '["message:2:42:0:7"]', "ids": '["message:2:42:0:7"]',
        "fileIds": '["501"]', "emoticon": '["🔥"]', "extractKeys": '["Common.OK"]',
    }
    required = [p for p in item.parameters if not p.omittable]
    rendered = []
    for p in required:
        if p.name in sample_args:
            val = sample_args[p.name]
        elif p.kind == "messageId":
            val = '"message:2:42:0:7"'
        elif p.kind == "peerId":
            val = '"peer:2:42"'
        elif p.kind == "mediaId":
            val = '"media:0:501"'
        elif p.kind == "bool":
            val = "false"
        elif p.kind in ("int32", "integer", "count", "count32", "offset"):
            val = "10"
        elif p.kind == "int64":
            val = '"42"'
        else:
            val = '"example"'
        rendered.append(f"{p.name}: {val}")
    return f"state data = nil from telegram.{item.binding.name}({', '.join(rendered)})"


def manifest(endpoints, writes=None):
    functions = [{
        "name": "telegram." + item.binding.name,
        "parameters": [p.name for p in item.parameters],
        "parameterDetails": [{
            "name": p.name,
            "type": VALIDATORS.get(p.kind, p.kind),
            "optional": p.omittable,
            "nullable": p.nullable,
            "default": p.default or None,
        } for p in item.parameters],
        "optional": sum(p.omittable for p in item.parameters),
        "kind": "source",
        "access": "user",
        "permission": item.binding.permission,
        "delivery": item.binding.mode,
        "live": item.binding.mode == "live",
        "asyncEligible": item.binding.mode != "live",
        "requiresConfirmation": False,
        "returnType": item.binding.result or item.method.get("signalValue", item.method.get("result", "Value")),
        "summary": item.summary,
        "examples": [example_for(item)],
    } for item in endpoints]
    functions += write_manifest_functions(writes or [])
    return json.dumps({
        "name": "telegram",
        "summary": "TelegramEngine reads, live event streams, power queries, and app-confirmed writes.",
        "functions": functions,
    }, ensure_ascii=False, indent=2) + "\n"


def inventory(methods, bound, endpoints, introduction, writes=()):
    groups = collections.defaultdict(list)
    bound_writes = write_bindings(writes)
    excluded = excluded_reasons()
    counts = collections.Counter()
    mode_counts = collections.Counter(item.binding.mode for item in endpoints)
    for method in methods:
        binding = bound.get((method["file"], method["line"]))
        classification, permission, status = classify(method, binding.binding if binding else None, bound_writes, excluded)
        counts[classification] += 1
        if classification == "Read-only":
            counts["Read-only bound" if binding else "Read-only held" if status.startswith("Held") else "Read-only open"] += 1
        signature = method["signature"].replace("|", "\\|").replace("`", "")
        location = f"{method['file']}#L{method['line']}"
        groups[method["owner"]].append(f"| [`{signature}`](../../../submodules/telegram-ios/submodules/TelegramCore/Sources/TelegramEngine/{location}) | {classification} | `{permission}` | {status} |")
    lines = [introduction.rstrip(), "", "## Inventory totals", "",
             f"- {len(methods)} public methods, including {sum('signalValue' in method for method in methods)} returning a Signal.",
             f"- {counts['Read-only']} read-only, {counts['Write']} bound to confirmed writes, {counts['Excluded']} excluded from writes, {counts['Mutating']} other mutating, and {counts['Sensitive']} sensitive or held for access review.",
             f"- Of the {counts['Read-only']} read-only methods, {counts['Read-only bound']} are bound as sources, {counts['Read-only held']} are held with the reason in their row, and {counts['Read-only open']} are unclassified.",
             f"- {len(bound)} methods bound and {len(methods) - len(bound)} deferred. {len(endpoints) - len(bound)} typed view adapters additionally use the generic engine data, view tracker, or context views.",
             f"- {len(endpoints)} sources in total: {mode_counts['live']} live, {mode_counts['progressive']} progressive, {mode_counts['once']} one-shot, and {mode_counts['sync']} sync.",
             "", "## Additional typed views", "", "| Source | Parameters | Permission | Delivery |", "| --- | --- | --- | --- |"]
    for item in endpoints:
        if not item.method:
            params = ", ".join(p.name + ("?" if p.omittable else "") for p in item.parameters)
            lines.append(f"| `telegram.{item.binding.name}` | `{params}` | `{item.binding.permission}` | {item.binding.mode} |")
    if writes:
        lines.append(write_inventory(writes))
    for group, rows in sorted(groups.items()):
        lines += ["", f"## {group}", "", "| Method | Classification | Permission | Status |", "| --- | --- | --- | --- |", *rows]
    return "\n".join([*lines, ""])


def fail(message):
    sys.stderr.write(f"generate.py: {message}\n")
    sys.exit(2)


def read_input(path, name):
    try:
        return path.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        fail(f"{name} is not UTF-8")
    except OSError as error:
        fail(f"{name}: {error.strerror}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("methods", type=pathlib.Path)
    parser.add_argument("root", type=pathlib.Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    try:
        methods = json.loads(read_input(args.methods, args.methods))
    except ValueError:
        fail(f"{args.methods} is not valid JSON")
    if not isinstance(methods, list) or not all(isinstance(method, dict) for method in methods):
        fail(f"{args.methods} must hold a list of methods")
    bound, endpoints = scan_bindings(methods)
    writes = bind_writes(methods)
    target = "packages/LoomTelegramAPI/Sources/LoomTelegramAPI"
    engine_reads = "packages/TelegramCoreBackend/Sources/TelegramEngineBackend"
    introduction = read_input(args.root / "tools/loom-telegram-gen/api-intro.md", "tools/loom-telegram-gen/api-intro.md")
    introduction = introduction.replace("](../../docs/loom/screens/", "](../screens/").replace("](../loom-plugins/", "](../../../tools/loom-plugins/")
    outputs = {
        f"{target}/TelegramReadSource.generated.swift": declarations(endpoints),
        f"{target}/TelegramWriteOperation.generated.swift": write_declarations(writes),
        f"{engine_reads}/LoomTelegramReadBackend.generated.swift": host(endpoints),
        f"{engine_reads}/LoomTelegramWriteBackend.generated.swift": write_host(writes),
        f"{engine_reads}/LoomTelegramReadModels.generated.swift": model_projections(),
        "docs/loom/engine/telegram-api.md": inventory(methods, bound, endpoints, introduction, writes),
    }
    stale = []
    for path, output in outputs.items():
        target_path = args.root / path
        if not args.check:
            target_path.write_text(output, encoding="utf-8", newline="\n")
        elif not target_path.exists() or target_path.read_text(encoding="utf-8") != output:
            stale.append(path)
    if stale:
        sys.exit("Regenerate " + ", ".join(stale))


if __name__ == "__main__":
    main()
