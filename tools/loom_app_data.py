import json
from collections import defaultdict

from l10n_generate import swift_string


def attribute(out, functions, field, name, result, default):
    groups = defaultdict(list)
    for function in functions:
        if field in function:
            groups[function[field]].append("." + function["appData"])
    out.extend([f"    public var {name}: {result} {{", "        switch self {"])
    for value, cases in groups.items():
        out.append(f"        case {', '.join(cases)}: return .{value}")
    out.extend([f"        default: return .{default}", "        }", "    }"])


SIMPLE_STEPS = {
    "identity", "peerId", "optionalPeerId", "emptyOrPeerId", "collectionId", "optionalCollectionId",
    "messageId", "sessionKey", "inviteLink", "languageCode", "stickerKind", "downloadKind",
    "notificationCategory", "notificationToggle", "businessMessageKind", "businessRecipients",
    "businessCategories", "businessHours", "coordinate", "optionalCoordinate", "entities",
    "reaction", "toneId", "optionalToneId", "toneTarget", "proxyServer", "adminRights", "truthy",
    "pollOptions", "shareStyle", "uuid", "animatedEmojiKey",
}


def int_bound(text, default):
    if not text:
        return default
    return {"i32": "Int(Int32.max)", "-i32": "Int(Int32.min)", "u32": "Int(UInt32.max)", "max": "Int.max", "min": "Int.min"}.get(text, text)


def step_expr(spec):
    if isinstance(spec, list):
        if spec and isinstance(spec[0], int):
            return ".intChoices([" + ", ".join(int_bound(str(item), str(item)) for item in spec) + "])"
        return ".choices([" + ", ".join(swift_string(item) for item in spec) + "])"
    if spec in SIMPLE_STEPS:
        return "." + spec
    if spec.startswith("nullable:"):
        return f".nullable({step_expr(spec[9:])})"
    if spec.startswith("shortcutEntries:"):
        return f".shortcutEntries({swift_string(spec[16:])})"
    if spec == "username":
        return ".username()"
    if spec == "username:stripAt":
        return ".username(stripAt: true)"
    if spec == "botUsername":
        return ".botUsername()"
    if spec == "botUsername:lower":
        return ".botUsername(lowercase: true)"
    if spec.startswith("peerIds:"):
        parts = spec.split(":")
        args = [f"limit: {parts[1]}"]
        if "nonEmpty" in parts[2:]:
            args.append("nonEmpty: true")
        if "keepDupes" in parts[2:]:
            args.append("dedupe: false")
        return f".peerIds({', '.join(args)})"
    if spec.startswith("text:"):
        head, _, prefix_spec = spec.partition(":prefixes=")
        parts = head.split(":")
        opts = {}
        for flag in parts[2:]:
            if flag in ("nonEmpty", "nullEmpty", "trimmed", "nonEmptyPrefix"):
                opts[flag] = "true"
            elif flag.startswith("chars="):
                opts["maxChars"] = flag[6:]
            elif flag.startswith("utf16="):
                opts["maxUTF16"] = flag[6:]
            elif flag.startswith("exclude="):
                opts["exclude"] = swift_string(flag[8:])
            else:
                raise ValueError(f"Unknown text flag: {flag}")
        if prefix_spec:
            opts["prefixes"] = "[" + ", ".join(swift_string(p) for p in prefix_spec.split("|")) + "]"
        args = [f"limit: {int_bound(parts[1], 'Int.max')}"]
        for key in ("nonEmpty", "nullEmpty", "maxChars", "maxUTF16", "trimmed", "prefixes", "nonEmptyPrefix", "exclude"):
            if key in opts:
                args.append(f"{key}: {opts[key]}")
        return f".text({', '.join(args)})"
    if spec.startswith("int:"):
        parts = spec.split(":")
        lo = int_bound(parts[1], "Int.min")
        hi = int_bound(parts[2], "Int.max")
        extra = ", coerce: false" if "strict" in parts[3:] else ""
        return f".intRange(min: {lo}, max: {hi}{extra})"
    if spec.startswith("clamp:"):
        parts = spec.split(":")
        return f".intClamp(min: {int_bound(parts[1], 'Int.min')}, max: {int_bound(parts[2], 'Int.max')})"
    if spec.startswith("double:"):
        parts = spec.split(":")
        lo = parts[1] or "-.infinity"
        hi = parts[2] or ".infinity"
        args = [f"min: {lo}", f"max: {hi}"]
        if "gt" in parts[3:]:
            args.append("exclusiveMin: true")
        if "lt" in parts[3:]:
            args.append("exclusiveMax: true")
        if "preserve" in parts[3:]:
            args.append("preserve: true")
        return f".doubleRange({', '.join(args)})"
    if spec.startswith("int64String"):
        parts = spec.split(":")[1:]
        args = []
        for flag in parts:
            if flag in ("nonZero", "coerce", "exact"):
                args.append(f"{flag}: true")
            elif flag.startswith("min="):
                args.append(f"min: {flag[4:]}")
            elif flag.startswith("max="):
                args.append(f"max: {flag[4:]}")
            else:
                raise ValueError(f"Unknown int64String flag: {flag}")
        return f".int64String({', '.join(args)})"
    if spec.startswith("array:"):
        rest = spec[6:]
        head, inner = rest.split(":", 1)
        args = []
        if head:
            args.append(f"max: {head}")
        while inner.startswith(("nonEmpty:", "unique:")):
            flag, inner = inner.split(":", 1)
            args.append(f"{flag}: true")
        return f".array({step_expr(inner)}" + (", " + ", ".join(args) if args else "") + ")"
    raise ValueError(f"Unknown app data step rule: {spec}")


def value_expr(value):
    if value is None:
        return ".null"
    if isinstance(value, bool):
        return ".bool(" + ("true" if value else "false") + ")"
    if isinstance(value, int):
        return f".int({value})"
    if isinstance(value, float):
        return f".double({value})"
    if isinstance(value, str):
        return f".string({swift_string(value)})"
    if isinstance(value, list):
        return ".list([" + ", ".join(value_expr(v) for v in value) + "])"
    if isinstance(value, dict):
        if not value:
            return ".record([:])"
        items = ", ".join(f"{swift_string(k)}: {value_expr(v)}" for k, v in value.items())
        return f".record([{items}])"
    raise ValueError(f"Unsupported default value: {value!r}")


def signature(out, functions):
    groups = defaultdict(list)
    for f in functions:
        params = f.get("parameters", [])
        types = f.get("parameterTypes", [])
        count = len(params)
        if len(types) != count or not 0 <= f.get("optional", 0) <= count:
            raise ValueError(f"Invalid app data signature for {f['name']}")
        conversions = f.get("coercions", {})
        checks = tuple(check(t, conversions.get(p)) for t, p in zip(types, params))
        rules = f.get("rules", {})
        if not set(rules).issubset(params):
            raise ValueError(f"Unknown rule parameter for {f['name']}: {set(rules) - set(params)}")
        steps = tuple(step_expr(rules[p]) if p in rules else ".identity" for p in params) if rules else ()
        defaults = tuple(value_expr(v) for v in f.get("defaults", []))
        groups[checks, count - f.get("optional", 0), steps, defaults].append("." + f["appData"])
    out.extend(["    var signature: AppDataSignature {", "        switch self {"])
    for (types, minimum, steps, defaults), cases in groups.items():
        parameters = ", ".join(types)
        extra = ""
        if steps:
            extra += f", steps: [{', '.join(steps)}]"
        if defaults:
            extra += f", defaults: [{', '.join(defaults)}]"
        out.append(f"        case {', '.join(cases)}: return AppDataSignature(minimum: {minimum}, parameters: [{parameters}]{extra})")
    out.extend(["        }", "    }"])


def check(t, conversion=None):
    if t.endswith("?"):
        return f".nullable({check(t[:-1], conversion)})"
    if conversion:
        return "." + conversion
    if t.startswith("[") and t.endswith("]"):
        return f".array({check(t[1:-1])})"
    return "." + {"value": "any", "int64": "int"}.get(t, t)


def optional_string_attribute(out, functions, field, name):
    groups = defaultdict(list)
    for function in functions:
        if field in function:
            groups[function[field]].append("." + function["appData"])
    if not groups:
        return
    out.extend([f"    public var {name}: String? {{", "        switch self {"])
    for value, cases in groups.items():
        out.append(f"        case {', '.join(cases)}: return {swift_string(value)}")
    out.extend(["        default: return nil", "        }", "    }"])


def generate(catalog, output, swift_name, swift_type):
    groups = defaultdict(list)
    commands = defaultdict(list)
    for library in json.loads(catalog.read_text(encoding="utf-8")):
        prefix = library["name"] + "."
        for function in library["functions"]:
            if "command" in function:
                short = function["name"].removeprefix(prefix)
                commands[function["command"]].append((prefix + short, {**function, "name": short}))
            if "appData" in function:
                if not function["name"].startswith(prefix):
                    function["name"] = prefix + function["name"]
                groups[function["kind"]].append(function)
    out = ["import LoomCore", ""]
    for kind, functions in groups.items():
        group = {"source": "Read", "action": "Action", "async": "Write"}[kind]
        out.append(f"public enum LoomAppData{group}: String, CaseIterable {{")
        for f in functions:
            out.append(f'    case {swift_name(f["appData"])} = {swift_string(f["name"])}')
        signature(out, functions)
        validation(out, functions, swift_name)
        attribute(out, functions, "backend", "scope", "LoomAppDataScope", "account")
        optional_string_attribute(out, functions, "host", "hostKey")
        if group in ("Read", "Action"):
            handlers = sorted({f["handler"] for f in functions if "handler" in f})
            if handlers:
                out.append("    public enum Handler { case direct, " + ", ".join(handlers) + " }")
                attribute(out, functions, "handler", "handler", "Handler", "direct")
        if group == "Read":
            out.append("    public enum Route { case shared, scoped, native, credentials, setting }")
            attribute(out, functions, "route", "route", "Route", "shared")
        out.extend(["}", ""])
        request(out, group, functions, swift_name, swift_type)
    for family, functions in commands.items():
        command(out, family, functions, swift_name, swift_type)
    records(out, groups["source"], swift_name, swift_type)
    with open(output, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(out))


def fields(f):
    if "normalizedFields" in f:
        return list(f["normalizedFields"].items())
    params = f.get("parameters", [])
    types = f.get("parameterTypes", [])
    limit = len(params) - f.get("optional", 0)
    return [(p, t + ("?" if i >= limit and not t.endswith("?") and t not in ("any", "value") else ""))
            for i, (p, t) in enumerate(zip(params, types))]


def request(out, group, functions, swift_name, swift_type):
    name = "Loom" + group + "Request"
    out.extend([f"public struct {name} {{", "    public enum Fields {"])
    for f in functions:
        params = ", ".join(f"{swift_name(p)}: {swift_type(t, False)}" for p, t in fields(f))
        out.append(f'        case {swift_name(f["appData"])}' + (f"({params})" if params else ""))
    out.extend(["    }", "", f"    public let operation: LoomAppData{group}", "    public let fields: Fields",
                "    let values: [Value]", "", f"    public init?(_ operation: LoomAppData{group}, _ arguments: [Value]) {{",
                "        guard let values = operation.normalized(arguments) else { return nil }",
                "        self.operation = operation", "        self.values = values", "        var decoder = AppDataDecoder(values)",
                "        do {", "            switch operation {"])
    for f in functions:
        case = f["appData"]
        parts = []
        for p, t in fields(f):
            call = decode(t)
            parts.append(f"{p}: {call}")
        suffix = "(" + ", ".join(parts) + ")" if parts else ""
        out.append(f"            case .{case}: fields = .{case}{suffix}")
    out.extend(["            }", "            guard decoder.finished else { throw AppDataDecoder.Invalid() }",
                "        } catch {", "            #if DEBUG", '            print("Invalid normalized fields for \\(operation.rawValue)")',
                "            #endif", "            return nil", "        }", "    }", "}", ""])


def validation(out, functions, swift_name):
    rules = defaultdict(list)
    for f in functions:
        if "validation" in f:
            rules[f["validation"]].append(f)
    out.extend(["    enum Validation {", "        case identity"])
    cases = []
    for rule, members in rules.items():
        params = max((f.get("parameters", []) for f in members), key=len)
        args = ", ".join(f"{swift_name(p)}: Value" for p in params)
        bindings = ", ".join(f"{p}: decoder.value()" for p in params)
        out.append(f"        case {swift_name(rule)}" + (f"({args})" if args else ""))
        names = ", ".join("." + f["appData"] for f in members)
        cases.append(f"        case {names}: return .{rule}" + (f"({bindings})" if bindings else ""))
    out.extend(["    }", "", "    func validation(_ values: [Value]) -> Validation {",
                "        var decoder = AppDataDecoder(values)", "        switch self {", *cases,
                "        default: return .identity", "        }", "    }"])


def decode(t):
    raw = t.rstrip("?")
    reader = {"[string]": "strings", "[int]": "integers", "[any]": "list", "[value]": "list", "value": "any"}.get(raw, raw)
    method = "optional" if t.endswith("?") else "required"
    return "decoder.value()" if reader == "any" else f"try decoder.{method}(.{reader})"


def command(out, family, functions, swift_name, swift_type):
    out.append(f"public enum Loom{family.capitalize()}Command {{")
    groups = defaultdict(list)
    cases = []
    workspace_groups = ("Operation", "Item", "Pair", "Edit")
    for name, f in functions:
        types = f.get("parameterTypes", [])
        if len(types) != len(f.get("parameters", [])):
            raise ValueError(f"Missing command signature for {name}")
        op = swift_name(f["name"])
        params = [swift_type(t, False) for t in types]
        args = [decode(t) for t in types]
        if family == "workspace" and len(types) < len(workspace_groups) and all(t == "string" for t in types):
            group = workspace_groups[len(types)]
            groups[group].append(op)
            args.insert(0, "." + op)
            op = group.lower()
        else:
            out.append("    case " + op + ("(" + ", ".join(params) + ")" if params else ""))
        cases.append(f"            case {swift_string(name)}:")
        checks = ", ".join(check(t) for t in types)
        cases.append(f"                guard AppDataSignature(minimum: {len(types)}, parameters: [{checks}]).accepts(values) else {{ throw AppDataDecoder.Invalid() }}")
        if "maxItems" in f:
            cases.append(f'                guard let count = values.first?.asList?.count, count <= {f["maxItems"]} else {{ throw AppDataDecoder.Invalid() }}')
        if "minimumValue" in f:
            cases.append(f'                guard let value = values.first?.asInt, value >= {f["minimumValue"]} else {{ throw AppDataDecoder.Invalid() }}')
        cases.append("                result = ." + op + ("(" + ", ".join(args) + ")" if args else ""))
    for group, names in groups.items():
        out.append(f"    public enum {group}: String, CaseIterable {{ case " + ", ".join(names) + " }")
        arity = workspace_groups.index(group)
        out.append(f"    case {group.lower()}({group}" + ", String" * arity + ")")
    names = ", ".join(swift_string(name) for name, _ in functions)
    out.extend(["", f"    static let actions = [{names}]", "",
                "    static func decode(_ name: String, _ values: [Value]) -> Self? {",
                "        var decoder = AppDataDecoder(values)", "        do {", "            let result: Self",
                "            switch name {", *cases, "            default: return nil", "            }",
                "            guard decoder.finished else { throw AppDataDecoder.Invalid() }", "            return result",
                "        } catch {", "            #if DEBUG", '            print("Invalid arguments for \\(name)")',
                "            #endif", "            return nil", "        }", "    }", "}", ""])


def encode_value(expr, t):
    if t.endswith("?"):
        inner = t[:-1]
        if inner in ("any", "value"):
            return expr
        return f"{expr}.map {{ {encode_value('$0', inner)} }} ?? .null"
    if t in ("any", "value"):
        return expr
    if t.startswith("[") and t.endswith("]"):
        elem = t[1:-1]
        if elem in ("any", "value"):
            return f"Value.list({expr})"
        return f"Value.list({expr}.map {{ {encode_value('$0', elem)} }})"
    ctor = {"number": "double", "int32": "int", "int64": "int"}.get(t, t)
    arg = f"Int({expr})" if t in ("int32", "int64") else expr
    return f"Value.{ctor}({arg})"


def records(out, functions, swift_name, swift_type):
    roots = {f.get("resultRoot") for f in functions}
    schemas = {}
    for f in functions:
        for name, fields in f.get("resultRecords", {}).items():
            if schemas.setdefault(name, fields) != fields:
                raise ValueError(f"Conflicting record definitions for {name}")
    out.append("public extension LoomAppData {")
    for name, fields in schemas.items():
        params = ", ".join(f"{swift_name(p)}: {swift_type(t, False)}" for p, t in fields.items())
        result = "LoomRecord" if name in roots else "Value"
        out.append(f"    static func {swift_name(name)}({params}) -> {result} {{")
        out.append("        [")
        for field, t in fields.items():
            out.append(f"            {swift_string(field)}: {encode_value(swift_name(field), t)},")
        out.extend(["        ]", "    }"])
    out.extend(["}", ""])
