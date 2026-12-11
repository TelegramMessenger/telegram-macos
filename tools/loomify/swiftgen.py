import json
import os
import re
import subprocess

from swiftscan import call_args, closure_parts, dedent, find_func, lines_of, match, split_top


def wrap(want, expr):
    if want == "bool":
        return ".bool(%s)" % expr
    if want == "string":
        return ".string(%s)" % expr
    if want == "enum":
        return '.string("\\(%s)")' % expr
    if want == "number":
        return ".int(Int(%s))" % expr
    return None


def imports_of(src):
    return [l.strip() for l in src.split("\n") if re.match(r"^\s*(@testable\s+)?import\s+\w+", l)]


def top_decls(code):
    out = []
    i = 0
    n = len(code)
    depth = 0
    start = None
    while i < n:
        c = code[i]
        if c == '"':
            from swiftscan import skip_string
            i = skip_string(code, i)
            continue
        if depth == 0 and start is None and not c.isspace():
            start = i
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0 and start is not None:
                out.append((start, i + 1))
                start = None
        elif c == "\n" and depth == 0 and start is not None:
            line = code[start:i].strip()
            nxt = code[i + 1:].lstrip()
            if line and not line.endswith(("{", "(", ",", "=")) and not nxt.startswith(("{", ".", ")")) and line.count("(") == line.count(")"):
                out.append((start, i))
                start = None
        i += 1
    if start is not None and code[start:].strip():
        out.append((start, n))
    return out


def state_struct(code):
    m = re.search(r"(private\s+|fileprivate\s+)?struct\s+State\b[^{]*\{", code)
    if not m:
        return None, None
    b = code.index("{", m.start())
    e = match(code, b)
    return (m.start(), e + 1), code[b + 1:e]


def state_init(body):
    fields = []
    for line in body.split("\n"):
        lm = re.match(r"^\s*(?:public\s+|fileprivate\s+|private\s+)?(var|let)\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([^=]+?)\s*(=.*)?$", line)
        if not lm or "{" in (lm.group(3) or ""):
            continue
        if lm.group(1) == "var" and lm.group(4):
            continue
        if lm.group(1) == "let" and lm.group(4):
            continue
        typ = lm.group(3).strip()
        fields.append((lm.group(2), typ))
    parts = []
    todo = False
    for name, typ in fields:
        if typ.endswith("?"):
            v = "nil"
        elif typ == "Bool":
            v = "false"
        elif typ == "String":
            v = '""'
        elif re.match(r"^U?Int(8|16|32|64)?$|^Double$|^CGFloat$|^Float$", typ):
            v = "0"
        elif typ.startswith("["):
            v = "[]" if ":" not in typ else "[:]"
        else:
            v = "<#%s#>" % typ
            todo = True
        parts.append("%s: %s" % (name, v))
    return ", ".join(parts), todo


def library(s, legacy_imports, state_body):
    L = []
    L.extend(sorted(set(legacy_imports + ["import LoomCore", "import LoomTelegram", "import InputDataUI"])))
    L.append("")
    if state_body is not None:
        L.append("struct %s: Equatable {" % s.state_type)
        L.extend(dedent_block(state_body, "    "))
        L.append("}")
        L.append("")
    L.append("enum %s {" % s.library_type)
    if state_body is not None:
        L.append("    static func record(_ %s: %s) -> Value {" % (s.state_param or "state", s.state_type))
        L.append("        .record([")
        L.append('            "ready": .bool(true),')
        for name, (want, swift) in s.fields.items():
            if name in s.item_fields:
                sub = s.item_fields[name]
                lv = "item"
                L.append('            "%s": .list(%s.map { item in .record([' % (name, swift))
                L.append('                "id": .string("\\(item)"), //TODOLOOM a stable id for the list key')
                for fn, (fw, fs) in sub.items():
                    expr = re.sub(r"^[A-Za-z_][A-Za-z0-9_]*\.", "item.", fs)
                    w = wrap(fw, expr)
                    L.append('                "%s": %s,%s' % (fn, w or ".null", "" if w else " //TODOLOOM " + fs))
                L.append("            ]) }),")
                continue
            w = wrap(want, swift)
            if w and not re.search(r"\barguments\b|\bcontext\b", swift):
                L.append('            "%s": %s,' % (name, w))
            else:
                L.append('            "%s": .null, //TODOLOOM %s' % (name, " ".join(swift.split())))
        L.append("        ])")
        L.append("    }")
        L.append("")
    params = ", ".join(p for p in s.host_params if not p.startswith("context:"))
    L.append("    static func make(context: any AccountContextProtocol%s) -> LoomLibraries {" % (", " + params if params else ""))
    L.append('        let libraries = LoomLibraries([LoomTelegramLibraries.library("%s")])' % s.lib)
    if s.fields or s.item_fields:
        L.append('        libraries.implementSource("%s.state") { _, _, update in' % s.lib)
        L.append("            //TODOLOOM keep a %s from the legacy signals below and call update(record(state)) on every change" % s.state_type)
        for l in s.legacy_pipeline:
            L.append("            //TODOLOOM legacy: " + l)
        L.append("            return {}")
        L.append("        }")
    for name, a in s.actions.items():
        L.append('        libraries.implementAction("%s.%s") { args, call in' % (s.lib, name))
        if a["params"]:
            L.append("            //TODOLOOM args: %s" % ", ".join("%s = args[%d]" % (p, i) for i, p in enumerate(a["params"])))
        for l in dedent(lines_of(a["legacy"] or "")):
            if l.strip():
                L.append("            //TODOLOOM legacy: " + l)
        L.append("        }")
    L.append("        return libraries")
    L.append("    }")
    L.append("}")
    return "\n".join(L) + "\n"


def dedent_block(body, ind):
    ls = dedent([l for l in body.split("\n")])
    while ls and not ls[0].strip():
        ls.pop(0)
    while ls and not ls[-1].strip():
        ls.pop()
    return [ind + re.sub(r"^(public|private|fileprivate)\s+", "", l) if l.strip() else "" for l in ls]


def declaration(s):
    functions = []
    if s.fields or s.item_fields:
        functions.append({"name": "state", "kind": "source", "access": "app",
                          "summary": "Source: TODOLOOM describe the record fields (ready, %s)." % ", ".join(list(s.fields)[:12])})
    for name, a in s.actions.items():
        function = {"name": name}
        if a["params"]:
            function["parameters"] = list(a["params"])
        function.update(kind="action", access="app", summary="TODOLOOM: what %s does." % name)
        functions.append(function)
    fields = {"name": s.lib, "summary": "TODOLOOM: what %s does, for an agent who never saw the code." % s.base}
    lines = ["  {"]
    lines.extend("    " + json.dumps(key) + ": " + json.dumps(value, ensure_ascii=False) + "," for key, value in fields.items())
    lines.append('    "functions": [')
    lines.append(",\n".join("      " + json.dumps(function, ensure_ascii=False, separators=(",", ": ")) for function in functions))
    lines.extend(["    ]", "  }"])
    return "\n".join(lines)


def patch_libraries(root, s):
    p = os.path.join(root, "packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json")
    with open(p, encoding="utf-8") as f:
        src = f.read()
    entries = json.loads(src)
    if any(entry["name"] == s.lib for entry in entries):
        return "exists"
    prefix = src[:src.rindex("]")].rstrip()
    with open(p, "w", encoding="utf-8") as f:
        f.write(prefix + ("," if entries else "") + "\n" + declaration(s) + "\n]\n")
    return "patched"


def host(s, legacy_src, keep_decls):
    f = s.controller
    L = []
    L.extend(imports_of(legacy_src))
    if "import InputDataUI" not in L:
        L.append("import InputDataUI")
    if "import LoomCore" not in L:
        L.append("import LoomCore")
    L.append("")
    for d in keep_decls:
        L.append(d)
        L.append("")
    header = f["header"].strip()
    if re.search(r"public\s+$", s.code[max(0, f["start"] - 20):f["start"]]):
        header = "public " + header
    ret = "ModalViewController?" if s.modal else "ViewController?"
    header = re.sub(r"->\s*[^{]+$", "-> " + ret + " ", header).rstrip()
    if "->" not in header:
        header += " -> " + ret
    L.append(header + " {")
    L.append("    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }")
    args = ", ".join("%s: %s" % (n, n) for n in s.host_param_names if n != "context")
    state = ", ".join('"%s": %s' % (k, v) for k, v in s.host_state)
    make = "LoomScreens.make(.bundled(id: \"%s\", bundle: .module), environment: environment, account: context" % s.screen_id
    if s.host_title:
        make += ", title: %s" % s.host_title
    if state:
        make += ", state: [%s]" % state
    make += ", libraries: %s.make(context: context%s))" % (s.library_type, ", " + args if args else "")
    L.append("    return " + make + (" as? ModalViewController" if s.modal else ""))
    L.append("}")
    return "\n".join(L) + "\n"


def lab(s, legacy_src, removed_ranges, state_ctor, state_todo):
    code = legacy_src
    for a, b in sorted(removed_ranges, reverse=True):
        code = code[:a] + code[b:]
    code = "\n".join(l for l in code.split("\n") if not re.match(r"^\s*(@testable\s+)?import\s+\w+", l))
    code = re.sub(r"\bState\b", s.state_type, code)
    code = re.sub(r"\n{3,}", "\n\n", code).strip("\n")
    stickers = re.findall(r"LocalAnimatedSticker\.([A-Za-z0-9_]+)", code)
    code = re.sub(r"[A-Za-z]+Hooks\.shared\.makeStickerHeaderItem\(\s*initialSize\s*,\s*stableId\s*,\s*([^,]+?)\s*,\s*LocalAnimatedSticker\.[A-Za-z0-9_]+\s*,\s*(.*)\)(\s*\n)", r"AnimatedStickerHeaderItem(initialSize, stableId: stableId, context: \1, sticker: nil, text: \2, image: labSticker)\3", code)
    code = re.sub(r"(AnimatedStickerHeaderItem\([^\n]*?)sticker:\s*LocalAnimatedSticker\.[A-Za-z0-9_]+", r"\1sticker: nil, image: labSticker", code) if "image: labSticker" not in code else code
    uses_context = re.search(r"%s\.context\b" % s.arguments_param, s.entries_fn["body"]) is not None
    arg_values = []
    for k, t in s.argument_types.items():
        if k == "context":
            arg_values.append("context: labContext()" if uses_context else "context: labContext()")
            continue
        tm = re.match(r"^\((.*?)\)\s*->", t.strip("() ") if t.startswith("((") else t)
        if t.strip().endswith("?") and "->" in t:
            arg_values.append("%s: nil" % k)
            continue
        if tm is not None:
            n = len([x for x in split_top(tm.group(1)) if x])
            arg_values.append("%s: { %s }" % (k, ("%s in" % ", ".join(["_"] * n)) if n else ""))
        else:
            arg_values.append("%s: <#%s#>" % (k, t))
    entries_args = []
    for label, v in s.entries_params:
        pm = re.match(r"^(?:(_)\s+)?([A-Za-z_][A-Za-z0-9_]*)?\s*:?\s*(.*)$", v)
        typ = v.split(":")[-1].strip() if ":" in v else v
        name = (label or "").strip()
        unlabeled = v.strip().startswith("_ ") or (label is None)
        if name in getattr(s, "param_slots", {}) and name in s.host_param_names:
            val = "false" if typ == "Bool" else '""' if typ == "String" else "0"
        elif "State" in typ:
            val = "state"
        elif "Arguments" in typ:
            val = "arguments"
        elif typ == "Bool":
            val = "false"
        else:
            val = "<#%s#>" % typ
        entries_args.append(val if unlabeled or label == "_" else "%s: %s" % (name, val))
    L = ["#if DEBUG"]
    L.extend(sorted(set(imports_of(legacy_src) + ["import LoomCore", "import LoomTelegram", "import LoomUI", "import InputDataUI"])))
    L.append("")
    L.append(code)
    L.append("")
    if stickers:
        L += ["private let labSticker = generateImage(NSMakeSize(120, 120), contextGenerator: { size, context in",
              "    context.clear(size.bounds)",
              "    context.setFillColor(NSColor(rgb: 0x3D7EBB).cgColor)",
              "    context.fillEllipse(in: size.bounds.insetBy(dx: 10, dy: 10))",
              "})", "",
              "private final class LabStickerControl: LoomNativeControl {",
              "    let imageView = ImageView()",
              "    var view: NSView { imageView }",
              "    init(_ image: CGImage?) {",
              "        imageView.image = image",
              "        imageView.sizeToFit()",
              "    }",
              "    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}",
              "}", ""]
    L.append("@objc(LoomLabScene_%s) public final class %s: NSObject {" % (s.screen_id.replace(".", "_"), s.lab_type))
    L.append('    @objc public static let variants = "default"')
    L.append('    @objc public var variant = "default"')
    if s.modal:
        w, h = s.modal_size or (500, 700)
        L.append("    @objc public let width: Double = %d" % max(500, w + 160))
        L.append("    @objc public let height: Double = %d" % max(640, h + 160))
    else:
        L.append("    @objc public let width: Double = 600")
        L.append("    @objc public let height: Double = 800")
    L.append("")
    if "context" in s.argument_types:
        L.append("    @objc public var context: AnyObject?")
        L.append("")
        L.append("    private func labContext() -> any AccountContextProtocol {")
        L.append("        context as! any AccountContextProtocol")
        L.append("    }")
        L.append("")
    L.append("    private func labState() -> %s {" % s.state_type)
    L.append("        //TODOLOOM fill the state for each `variant`")
    L.append("        return %s(%s)" % (s.state_type, state_ctor))
    L.append("    }")
    L.append("")
    L.append("    @objc public func legacy() -> NSObject {")
    L.append("        let state = labState()")
    L.append("        let arguments = Arguments(%s)" % ", ".join(arg_values))
    L.append("        let controller = InputDataController(dataSignal: .single(InputDataSignalValue(entries: %s(%s))), title: %s, hasDone: %s)" % (s.entries_fn["name"], ", ".join(entries_args), s.title_expr.strip(), "true" if s.has_done else "false"))
    if s.modal:
        size = ", size: NSMakeSize(%d, %d)" % s.modal_size if s.modal_size else ""
        L.append("        let modal = InputDataModalController(controller, modalInteractions: ModalInteractions(acceptTitle: %s, accept: {}, singleButton: true)%s)" % (s.modal_button or "strings().modalDone", size))
        if s.close_button:
            L.append("        controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {})")
        if s.background_card:
            L.append("        controller.getBackgroundColor = { theme.colors.background }")
        L.append("        return modal")
    else:
        L.append("        return controller")
    L.append("    }")
    L.append("")
    L.append("    @objc public func loom(_ environment: AnyObject) -> NSObject? {")
    L.append("        guard let environment = environment as? LoomUIEnvironment else { return nil }")
    L.append("        let stubs = LoomTelegramLibraries.registry()")
    if s.fields or s.item_fields:
        L.append("        let record = %s.record(labState())" % s.library_type)
        L.append('        stubs.implementSource("%s.state") { _, _, update in update(record); return {} }' % s.lib)
    state = ", ".join('"%s": %s' % (k, v) for k, v in s.host_state)
    media = ', media: { element, _ in (element.style.image as String?)?.hasPrefix("lottie:") == true ? LabStickerControl(labSticker) : nil }' if stickers else ""
    L.append('        return LoomScreens.make(.bundled(id: "%s", bundle: .module), environment: environment, account: nil%s%s, libraries: stubs%s)' % (s.screen_id, ", title: %s" % s.host_title if s.host_title else "", ", state: [%s]" % state if state else "", media))
    L.append("    }")
    L.append("}")
    L.append("#endif")
    return "\n".join(L) + "\n"


def flow_test(s, loom_rel):
    name = s.base + "FlowTests"
    L = ["import XCTest", "@testable import LoomCompiler", "@testable import LoomCore", "import LoomTelegram", "",
         "final class %s: XCTestCase {" % name,
         "    private func source() throws -> String {",
         "        var root = URL(fileURLWithPath: #filePath)",
         "        for _ in 0..<4 { root.deleteLastPathComponent() }",
         '        return try String(contentsOf: root.appendingPathComponent("%s"), encoding: .utf8)' % loom_rel,
         "    }", "",
         "    func testRendersAndActs() throws {",
         "        let libraries = LoomTelegramLibraries.registry()",
         "        var calls: [String] = []"]
    if s.fields or s.item_fields:
        L.append('        libraries.implementSource("%s.state") { _, _, update in update(.record(["ready": .bool(true)])); return {} } //TODOLOOM a realistic record' % s.lib)
    for a in s.actions:
        L.append('        libraries.implementAction("%s.%s") { args, _ in calls.append(([("%s")] + args.map { $0.text }).joined(separator: " ")) }' % (s.lib, a, a))
    L += ["        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())",
          "        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)",
          "        runtime.activateSources()",
          "        _ = runtime.flush()",
          "        var ids: [String: Element] = [:]",
          "        func visit(_ e: Element) { if !e.style.id.isEmpty { ids[e.style.id] = e }; e.children.forEach(visit) }",
          "        visit(runtime.root)"]
    static = [i for i in s.static_ids if i]
    if static:
        L.append("        for id in [%s] { XCTAssertNotNil(ids[id], id) }" % ", ".join('"%s"' % i for i in static))
    if s.first_action:
        rid, call = s.first_action
        aname = call.split("(")[0].split(".")[-1]
        L += ["        let row = try XCTUnwrap(ids[%s])" % rid,
              "        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)",
              "        RunLoop.main.run(until: Date().addingTimeInterval(0.05))",
              '        XCTAssertEqual(calls.first?.split(separator: " ").first.map(String.init), "%s") //TODOLOOM assert the arguments and the final state' % aname]
    else:
        L.append("        //TODOLOOM tap rows by id and assert the library calls and the final state")
    L += ["    }", "}"]
    return name, "\n".join(L) + "\n"


def patch_package(root, s):
    p = os.path.join(root, "packages", s.package, "Package.swift")
    src = open(p).read()
    changed = []
    if 'package(name: "Loom"' not in src and '"../Loom"' not in src:
        i = src.index("dependencies: [") + len("dependencies: [")
        src = src[:i] + '\n        .package(name: "Loom", path: "../Loom"),' + src[i:]
        changed.append("Loom package")
    if 'package(name: "LoomTelegram"' not in src and '"../LoomTelegram"' not in src:
        i = src.index("dependencies: [") + len("dependencies: [")
        src = src[:i] + '\n        .package(name: "LoomTelegram", path: "../LoomTelegram"),' + src[i:]
        changed.append("LoomTelegram package")
    tm = re.search(r'\.target\(\s*name:\s*"%s"' % re.escape(s.module), src)
    if not tm:
        return changed + ["TODOLOOM target %s not found" % s.module]
    open_at = src.index("(", tm.start())
    close = match(src, open_at)
    target = src[open_at:close + 1]
    new = target
    for prod in ("LoomCore", "LoomTelegram", "LoomUI"):
        if 'name: "%s"' % prod not in new:
            dm = re.search(r"dependencies:\s*\[", new)
            if dm:
                e = match(new, dm.end() - 1)
                inner = new[dm.end():e].rstrip()
                sep = "" if inner.endswith(",") or not inner.strip() else ","
                new = new[:dm.end()] + inner + sep + '\n                .product(name: "%s", package: "%s")' % (prod, "LoomTelegram" if prod == "LoomTelegram" else "Loom") + "\n            " + new[e:]
                changed.append(prod)
    if "LoomScreensPlugin" not in new:
        em = re.search(r"exclude:\s*\[", new)
        if em:
            if '"Loom"' not in new[em.end():match(new, em.end() - 1)]:
                new = new[:em.end()] + '"Loom", ' + new[em.end():]
        else:
            km = re.search(r",\s*(sources|resources|publicHeadersPath|swiftSettings|cSettings|cxxSettings|linkerSettings|plugins)\s*:", new)
            if km:
                new = new[:km.start()] + ',\n            exclude: ["Loom"]' + new[km.start():]
            else:
                new = new[:-1].rstrip() + ',\n            exclude: ["Loom"])'
        pm = re.search(r"plugins:\s*\[", new)
        plugin = '.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")'
        if pm:
            new = new[:pm.end()] + plugin + ", " + new[pm.end():]
        else:
            new = new[:-1].rstrip() + ',\n            plugins: [' + plugin + '])'
        changed.append("Loom screens plugin")
    if new != target:
        src = src[:open_at] + new + src[close + 1:]
    tools = re.match(r"// swift-tools-version:\s*5\.[0-8]\b", src)
    if tools:
        src = "// swift-tools-version:5.9" + src[tools.end():]
        changed.append("tools 5.9")
    if changed:
        open(p, "w").write(src)
    return changed


def callers(root, name, legacy_path):
    try:
        out = subprocess.run(["git", "grep", "-n", r"\b%s(" % name, "--", "packages", "Telegram-Mac"], cwd=root, capture_output=True, text=True).stdout
    except Exception:
        return []
    return [l for l in out.splitlines() if not l.startswith(legacy_path + ":") and "func " + name not in l]
