import collections
import json
import re
from dataclasses import dataclass

from writes import ADMIN_RIGHTS, PERMISSIONS, WRITES, excluded_reasons


KINDS = {
    "string", "bool", "integer", "int32", "int64", "peerId", "messageId", "peerIds", "messageIds", "nonemptyMessageIds",
    "writeText", "draftText", "pollQuestion", "pollOptions", "scheduleTimestamp", "muteDuration", "reactionKey", "cursor", "strings",
}
GETTERS = {
    "peerId": "arguments.peerId({index}).map(peerID)",
    "messageId": "arguments.messageId({index}).map(messageID)",
    "peerIds": "arguments.peerIds({index})?.map(peerID)",
    "messageIds": "arguments.messageIds({index})?.map(messageID)",
    "nonemptyMessageIds": "arguments.messageIds({index})?.map(messageID)",
    "int64": "arguments.int64({index})",
    "int32": "arguments.int32({index})",
    "bool": "arguments.bool({index})",
    "integer": "arguments.integer({index})",
    "muteDuration": "arguments.integer({index})",
    "scheduleTimestamp": "arguments.integer({index})",
    "pollOptions": "arguments.strings({index})",
    "strings": "arguments.strings({index})",
}
MANIFEST_TYPES = {
    "peerId": "peerId", "messageId": "messageId", "messageIds": "[messageId]", "nonemptyMessageIds": "[messageId]",
    "peerIds": "[peerId]", "int64": "int64", "bool": "bool", "int32": "int32", "integer": "int",
    "scheduleTimestamp": "int", "muteDuration": "int", "pollOptions": "[string]", "strings": "[string]",
}


@dataclass
class WriteParameter:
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
        return f".init({json.dumps(self.name)}, .{self.kind}{flags})"

    def getter(self, index):
        return GETTERS.get(self.kind, "arguments.string({index})").format(index=index)


def parse_parameters(spec):
    parameters = []
    seen = set()
    for token in spec.split():
        name, _, rest = token.partition(":")
        if name in seen:
            raise ValueError(f"duplicate write parameter {name}")
        seen.add(name)
        kind, _, default = rest.partition("=")
        nullable = kind.endswith("?")
        kind = kind.rstrip("?")
        if kind not in KINDS:
            raise ValueError(f"unknown write parameter kind {kind}")
        parameters.append(WriteParameter(name, kind, default, nullable))
    optional_found = False
    for parameter in parameters:
        if optional_found and not parameter.omittable:
            raise ValueError("a required write argument follows an omittable one")
        optional_found |= parameter.omittable
    return parameters


@dataclass
class BoundWrite:
    write: object
    parameters: list
    method: dict

    def index(self, name):
        for position, parameter in enumerate(self.parameters):
            if parameter.name == name:
                return position
        raise ValueError(f"{self.write.case} has no parameter {name}")


def validate(item):
    write = item.write
    if write.permission not in PERMISSIONS:
        raise ValueError(f"{write.case} uses unknown permission {write.permission}")
    for permission in write.accepted.split():
        if permission not in PERMISSIONS:
            raise ValueError(f"{write.case} accepts unknown permission {permission}")
    if write.admin and write.admin not in ADMIN_RIGHTS:
        raise ValueError(f"{write.case} uses unknown admin right {write.admin}")
    if write.hand:
        return
    if not write.call:
        raise ValueError(f"{write.case} has no backend call")
    if not write.text and not write.preview:
        raise ValueError(f"{write.case} has no exact preview")
    if write.undo_value and write.capture:
        raise ValueError(f"{write.case} captures and derives the undo value")
    if write.own and item.parameters[item.index(write.own)].kind not in ("messageId", "messageIds", "nonemptyMessageIds"):
        raise ValueError(f"{write.case} checks ownership of a non-message parameter")
    for name in re.findall(r"\{(\w+)\}", write.preview):
        if name != "chat":
            item.index(name)
    for _, name in write.fields:
        item.index(name)
    target_parameter(item)


def bind_writes(methods, writes=WRITES):
    by_name = collections.defaultdict(list)
    for method in methods:
        section = method["owner"].split(".")[-1]
        by_name[f"{section}.{method['name']}"].append(method)
    bound = []
    cases = set()
    for write in writes:
        if write.case in cases:
            raise ValueError(f"duplicate write {write.case}")
        cases.add(write.case)
        method = {}
        if write.engine:
            candidates = by_name.get(write.engine, [])
            if not candidates:
                raise ValueError(f"{write.case} binds missing engine method {write.engine}")
            method = candidates[0]
        item = BoundWrite(write, parse_parameters(write.parameters), method)
        validate(item)
        bound.append(item)
    excluded = excluded_reasons()
    for name in excluded:
        if name not in by_name:
            raise ValueError(f"excluded engine method {name} no longer exists")
    for item in bound:
        if item.write.engine in excluded:
            raise ValueError(f"{item.write.engine} is both excluded and bound")
    return bound


def write_bindings(bound):
    mapping = collections.defaultdict(list)
    for item in bound:
        if item.write.engine:
            mapping[item.write.engine].append(item.write)
    return mapping


def target_parameter(item):
    if item.write.target:
        return item.index(item.write.target)
    for kind in ("peerId", "messageId"):
        for position, parameter in enumerate(item.parameters):
            if parameter.kind == kind:
                return position
    return None


def grouped_switch(lines, name, swift_type, bound, expression):
    groups = collections.defaultdict(list)
    for item in bound:
        groups[expression(item)].append("." + item.write.case)
    lines += ["", f"    public var {name}: {swift_type} {{", "        switch self {"]
    for result, cases in groups.items():
        lines += [f"        case {', '.join(cases)}: return {result}"]
    lines += ["        }", "    }"]


def optional(value, render):
    return "nil" if value is None or value == "" else render(value)


def write_declarations(bound):
    lines = ["import LoomCore", "", "public enum TelegramWriteOperation: String, CaseIterable, Equatable, Hashable {"]
    lines += [f"    case {item.write.case} = {json.dumps(item.write.name)}" for item in bound]

    def accepted(item):
        permissions = [item.write.permission, *item.write.accepted.split()]
        return "[" + ", ".join(f".init(rawValue: {json.dumps(p)})" for p in permissions) + "]"

    def fields(item):
        slots = [f".init(label: {json.dumps(label, ensure_ascii=False)}, parameter: {item.index(name)})" for label, name in item.write.fields]
        slots += [f".init(label: {json.dumps(label, ensure_ascii=False)}, value: {json.dumps(value, ensure_ascii=False)})" for label, value in item.write.extra.items()]
        return "[" + ", ".join(slots) + "]"

    properties = [
        ("permission", "TelegramReadPermission", lambda item: f".init(rawValue: {json.dumps(item.write.permission)})"),
        ("acceptedPermissions", "Set<TelegramReadPermission>", accepted),
        ("parameters", "[TelegramReadParameter]", lambda item: "[" + ", ".join(p.swift() for p in item.parameters) + "]"),
        ("isUndoable", "Bool", lambda item: "true" if item.write.is_undoable else "false"),
        ("isDestructive", "Bool", lambda item: "true" if item.write.destructive else "false"),
        ("isGenerated", "Bool", lambda item: "false" if item.write.hand else "true"),
        ("adminRight", "TelegramWriteAdminRight?", lambda item: optional(item.write.admin, lambda v: "." + v)),
        ("targetParameter", "Int?", lambda item: optional(target_parameter(item), str)),
        ("ownMessagesParameter", "Int?", lambda item: optional(item.write.own, lambda v: str(item.index(v)))),
        ("exactTextParameter", "Int?", lambda item: optional(item.write.text, lambda v: str(item.index(v)))),
        ("previewSentence", "String?", lambda item: optional(item.write.preview, lambda v: json.dumps(v, ensure_ascii=False))),
        ("previewFields", "[TelegramWritePreviewSlot]", fields),
    ]
    for name, swift_type, expression in properties:
        grouped_switch(lines, name, swift_type, bound, expression)
    lines += ["", "    public var title: String { descriptionFields.title }",
              "    public var summary: String { descriptionFields.summary }",
              "    public var example: String { descriptionFields.example }", "",
              "    private var descriptionFields: (title: String, summary: String, example: String) {", "        switch self {"]
    for item in bound:
        fields = (item.write.title, item.write.full_summary, item.write.example)
        text = ", ".join(json.dumps(field, ensure_ascii=False) for field in fields)
        lines.append(f"        case .{item.write.case}: return ({text})")
    lines += ["        }", "    }"]
    return "\n".join([*lines, "}", ""])


def referenced(template, name):
    pattern = re.compile(r"(?<![\w.])" + re.escape(name) + r"\b")
    for match in pattern.finditer(template):
        if re.match(r"\s*:", template[match.end():]):
            prefix = template[:match.start()].rstrip()
            if prefix.endswith(("(", ",")):
                continue
        return True
    return False


def bindings(item, template):
    lines, required = [], []
    for index, parameter in enumerate(item.parameters):
        if not referenced(template, parameter.name):
            continue
        getter = parameter.getter(index)
        if parameter.nullable or parameter.default == "nil":
            lines.append(f"            let {parameter.name} = {getter}")
        elif parameter.default:
            lines.append(f"            let {parameter.name} = {getter} ?? {parameter.default}")
        else:
            required.append(f"let {parameter.name} = {getter}")
    if required:
        lines.insert(0, "            guard " + ", ".join(required) + " else { return fail() }")
    return lines


def write_host(bound):
    generated = [item for item in bound if not item.write.hand]
    lines = ["import LoomCore", "import LoomTelegramAPI", "import Postbox", "import SwiftSignalKit", "import TelegramCore",
             "", "extension LoomTelegramEngineWriteBackend {",
             "    func executeGeneratedWrite(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments,",
             "                               completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void) {",
             "        func fail() { completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue))) }",
             "        switch operation {"]
    for item in generated:
        write = item.write
        uses = " ".join([write.call, write.capture, write.result, write.undo_value])
        lines.append(f"        case .{write.case}:")
        lines += bindings(item, uses)
        previous = "previous" if write.capture else "nil"
        call = f"perform(operation, arguments: arguments, previous: {previous}, {write.call}, completion: completion"
        if write.result:
            call += f", result: {{ value in {write.result} }}"
        if not write.capture and write.undo_value:
            call += f", undoValue: {{ value in {write.undo_value} }}"
        if write.capture:
            lines += [f"            capture({write.capture}) {{ [self] previous in", f"                {call})", "            }"]
        else:
            lines.append(f"            {call})")
    lines += ["        default:", "            completion(.failure(TelegramAPIError(.featureUnavailable, operation: operation.rawValue)))",
              "        }", "    }", "",
              "    func executeGeneratedUndo(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, previous: Value,",
              "                              completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {",
              "        func fail() { completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue))) }",
              "        switch operation {"]
    for item in generated:
        if not item.write.undo:
            continue
        lines.append(f"        case .{item.write.case}:")
        lines += bindings(item, item.write.undo)
        lines.append(f"            revert(operation, {item.write.undo}, completion: completion)")
    lines += ["        default: fail()",
              "        }", "    }", "}", ""]
    return "\n".join(lines)


def write_manifest_functions(bound):
    functions = []
    for item in bound:
        write = item.write
        functions.append({
            "name": write.name,
            "parameters": [p.name for p in item.parameters],
            "parameterDetails": [{
                "name": p.name,
                "type": MANIFEST_TYPES.get(p.kind, "string"),
                "nullable": p.nullable,
            } for p in item.parameters],
            "optional": sum(p.omittable for p in item.parameters),
            "kind": "async",
            "access": "user",
            "permission": None if write.case == "undo" else write.permission,
            "delivery": "write",
            "live": False,
            "asyncEligible": True,
            "requiresConfirmation": True,
            "returnType": "WriteResult",
            "summary": write.full_summary,
            "examples": [write.example],
        })
    return functions


def write_inventory(bound):
    lines = ["", "## Confirmed write operations", "",
             "Generated from `tools/loom-telegram-gen/writes.py`. Every write is proposed by a foreground document and runs only after the user approves the exact preview in Telegram's own sheet.", "",
             "| Operation | Parameters | Permission | Engine method | Checks | Undo |", "| --- | --- | --- | --- | --- | --- |"]
    for item in bound:
        write = item.write
        params = ", ".join(p.name + ("?" if p.omittable else "") for p in item.parameters)
        permissions = write.permission_note or " or ".join(f"`{p}`" for p in [write.permission, *write.accepted.split()])
        checks = []
        if write.admin:
            checks.append(f"admin: {write.admin}")
        if write.own:
            checks.append("own messages, exact text shown")
        if write.destructive:
            checks.append("destructive")
        undo = "Yes" if write.is_undoable else "No"
        engine = f"`{write.engine}`" if write.engine else "app code"
        lines.append(f"| `{write.name}` | `{params}` | {permissions} | {engine} | {', '.join(checks) or '—'} | {undo} |")
    lines += ["", "## Excluded write methods", "",
              "These TelegramEngine methods stay unavailable to documents and add-ons.", "",
              "| Group | Reason | Methods |", "| --- | --- | --- |"]
    from writes import EXCLUDED
    for group, (reason, names) in EXCLUDED.items():
        lines.append(f"| `{group}` | {reason} | {', '.join('`' + n + '`' for n in names.split())} |")
    return "\n".join(lines)
