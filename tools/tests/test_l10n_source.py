from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from l10n_source import find_targets, rewrite, scan_source


class SourceScanTests(unittest.TestCase):
    def test_swift_interpolation_and_comments(self):
        source = r'''/* strings().comment /* strings().nested */ */
let plain = "strings().notACall"
let raw = #"\#(Localization.strings().chatInvoice("Bob", "5"))"#
let multiline = """
    \(L10n.peerDeletedUser)
    """
let typed = L.alert.`default`
let regex = #/strings().pattern/#
'''
        references = scan_source(Path("Swift.swift"), source)
        self.assertEqual(
            [(ref.line, ref.kind, ref.spelling) for ref in references],
            [(3, "legacy", "chatInvoice"), (5, "legacy", "peerDeletedUser"), (7, "typed", "alert.`default`")],
        )
        entries = {
            "chatInvoice": SimpleNamespace(typed="chat.invoice", params=[SimpleNamespace(label="sender"), SimpleNamespace(label="amount")]),
            "peerDeletedUser": SimpleNamespace(typed="peer.deletedUser", params=[]),
        }
        migrated = rewrite(source, references, entries)
        self.assertIn(r'\#(L.chat.invoice(sender: "Bob", amount: "5"))', migrated)
        self.assertIn(r'\(L.peer.deletedUser)', migrated)
        self.assertIn("strings().comment", migrated)

    def test_lexical_shadowing_uses_generated_l_only_outside_shadow(self):
        source = """func render(_ L: Model) { use(L.custom.value) }
func renderAgain() {
    let L = Model()
    use(L.inAppLinks.value)
}
items.map { L in L.item.label }
let visible = L.chat.title
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(7, "chat.title")],
        )

    def test_swift_closure_parameters_shadow_l_only_inside_the_closure(self):
        source = """items.map { (L: Model) in L.item.label }
items.enumerated().map { index, L in L.item.label }
items.map { (L) in L.item.label }
items.map { (item: Model) in L.chat.title }
items.map { (L.chat.title, $0) }
let visible = L.alert.ok
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(4, "chat.title"), (5, "chat.title"), (6, "alert.ok")],
        )

    def test_swift_optional_binding_shadows_l_only_inside_the_if_body(self):
        source = """func demo(_ x: Int?) {
    if let L = x { print(L.demo.title) }
    print(L.alert.ok)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(3, "alert.ok")],
        )

    def test_swift_optional_binding_ends_with_the_if_block(self):
        source = """func demo(_ x: Int?) {
    if let number = x { print(number) }
    print(L.demo.title)
}
"""
        for name in ("number", "L"):
            with self.subTest(binding=name):
                self.assertEqual(
                    [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source.replace("number", name))],
                    [(3, "demo.title")],
                )

    def test_swift_conditional_binding_chain_and_while_shadow_only_their_body(self):
        source = """func render(_ x: Int?, _ y: Int?) {
    if x != nil, let L = y { print(L.demo.title) }
    while let L = x { print(L.alert.ok) }
    if case let L? = x { print(L.peerDeletedUser) }
    print(L.chat.title)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(5, "chat.title")],
        )

    def test_swift_conditional_binding_shadows_l_only_on_success(self):
        source = """func render(_ item: Model?) {
    if let L = lookup(item, L.chat.title), L.item.enabled {
        use(L.item.label)
    } else {
        use(L.alert.cancel)
    }
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(2, "chat.title"), (5, "alert.cancel")],
        )

    def test_swift_guard_uses_outer_l_in_initializer_and_else(self):
        source = """func render() -> Label {
    guard let L = makeItem(L.demo.title),
          let tag = choose({ L.row.value }) else {
        return L.demo.fallback
    }
    use(L.row.value)
    return tag
}
func nested(_ L: Item, _ x: Item?) -> Label {
    guard let L = x else { return L.row.value }
    return L.row.value
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(2, "demo.title"), (4, "demo.fallback")],
        )

    def test_swift_guard_binding_shadows_l_for_the_rest_of_the_scope(self):
        source = """func demo(_ x: Int?) {
    guard let L = x else { return }
    print(L.demo.title)
}
func other() {
    print(L.alert.ok)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(6, "alert.ok")],
        )

    def test_swift_for_loop_binding_shadows_l_only_inside_the_body(self):
        source = """func render(_ items: [Model]) {
    for L in items { print(L.item.label) }
    for (index, L) in items.enumerated() { print(L.item.label, index) }
    print(L.chat.title)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(4, "chat.title")],
        )

    def test_swift_for_loop_shadows_l_from_where_through_the_body(self):
        source = """for (index, L) in makeItems({ L.chat.title }, L.alert.ok).enumerated()
    where matches(L.item.label, { L.item.enabled }) {
    for L in L.item.children { print(L.item.label) }
    print(index, L.item.label)
}
print(L.common.cancel)
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(1, "chat.title"), (1, "alert.ok"), (6, "common.cancel")],
        )

    def test_swift_for_loop_distinguishes_header_closures_from_the_body(self):
        source = """for L in [1].map { _ in L.common.cancel } { print(L.item.label) }
for L in [L.common.ok] where { L.item.active }() { print(L.item.label) };
{ print(L.chat.title) }()
for L in items { print(L.item.label) }
print(L.alert.ok)
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(1, "common.cancel"), (2, "common.ok"), (3, "chat.title"), (5, "alert.ok")],
        )

    def test_swift_for_loop_separates_spaced_closure_calls_from_new_statements(self):
        source = """for L in [makeItem(L.common.cancel)] where { L.item.active } () { print(L.item.label) }
(print(L.common.ok))
for L in [1].map { _ in makeItem(L.alert.ok) } + models { print(L.item.label) };
{ print(L.chat.title) } ()
"""
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["common.cancel", "common.ok", "alert.ok", "chat.title"],
        )

    def test_swift_for_loop_ends_before_expressions_on_the_next_line(self):
        for newline in ("\n", "\r", "\r\n"):
            with self.subTest(newline=newline):
                source = newline.join([
                    "for L in models { print(L.label.count) }",
                    ".init(L.common.cancel) as String",
                    "for L in models { print(L.label.count) }",
                    "(print(L.common.ok))",
                    "for L in models where Double(L.label.count) > 0.0 { print(L.label.count) }",
                    "{ print(L.chat.title) }",
                    "    .self()",
                ])
                self.assertEqual(
                    [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
                    ["common.cancel", "common.ok", "chat.title"],
                )

    def test_swift_for_loop_closures_shadow_l_only_in_their_body(self):
        source = """for L in models.map({ (L: Model) -> Int in L.label.count }) { print(L) }
for L in models.map({ L -> Int in L.label.count }) { print(L) }
for L in models.map({ (_ L: Model) in L.label.count }) { print(L) }
for L in models.map({ (`L`: Model) in L.label.count }) { print(L) }
for L in models.map({ [unowned(safe) L = models[0]] _ in L.label.count }) { print(L) }
for L in models.map({ [`L` = models[0]] _ in L.label.count }) { print(L) }
for L in models.map({ `L` in L.label.count }) { print(L) }
for L in models.map({ [L = Model(label: L.common.cancel)] _ in L.label.count }) { print(L) }
for L in try models.map({ (L: Model) throws -> Int in L.label.utf8.count }) { print(L) }
for L in try models.map({ (L: Model) throws(Problem) in L.label.utf8.count }) { print(L) }
for L in try await mapped({ @Sendable (L: Model) async throws -> Int in L.label.utf8.count }) { print(L) }
for L in try models.map({ (item: Model) throws -> String in L.common.ok }) { print(L) }
for L in models.map({ [s = L.common.cancel] (L: Model) in s + L.label.text }) { print(L) }
for L in items.map({ (_ item: L) -> L in L(title: L.chat.title) }) { print(L) }
for L in models.map({ [s = "\\(models.map { L in L.common.cancel })"] L in s + String(L.label.count) }) { print(L) }
"""
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["common.cancel", "common.ok", "common.cancel", "chat.title", "common.cancel"],
        )

    def test_swift_for_loop_local_bindings_shadow_l_after_the_initializer(self):
        source = """for L in models.enumerated().map({ pair in
    let (_, L) = pair
    return L.label.count
}) { print(L) }
for L in models.map({ item in
    let upper = item.label.uppercased(), L = item
    return upper + L.label.text
}) { print(L) }
for L in models.map({ item in
    let (L, _): (Model, Int) = (Model(label: L.common.cancel), 0)
    return L.label.count
}) { print(L) }
for L in models.map({ item in
    let label: String = item.label, L: Model = item
    return label + L.label.text
}) { print(L) }
for L in models.map({ item in
    let header = item.label +
        "!", L = item
    return header + L.label.text
}) { print(L) }
for L in models.map({ item in
    let dict = Dictionary<String, Int>(), L = item
    return dict.count + L.label.count
}) { print(L) }
print(L.common.ok)
"""
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["common.cancel", "common.ok"],
        )

    def test_swift_for_loop_local_binding_after_postfix_operator(self):
        for binding, expected in (
            ("L = models.first!", ["common.ok"]),
            ("n = 0, L = models.first!", ["common.ok"]),
            ("(_, L) = models.enumerated().first!", ["common.ok"]),
            ("L = models.first ??\n        Model(label: L.common.cancel)", ["common.cancel", "common.ok"]),
        ):
            with self.subTest(binding=binding):
                source = f"""for L in models.map({{ item in
    let {binding}
    print(L.label.count)
    return item.label
}}) {{ print(L) }}
print(L.common.ok)
"""
                self.assertEqual([ref.spelling for ref in scan_source(Path("Swift.swift"), source)], expected)

    def test_swift_for_loop_preserves_local_metatype_aliases(self):
        path = Path("Swift.swift")
        entries = {"commonCancel": SimpleNamespace(typed="common.cancel", params=[])}
        for value in ("L10n.self", "Localization.strings()"):
            with self.subTest(value=value):
                declaration = f"    let L = {value}\n"
                source = "for L in models.map({ item in\n" + declaration + "    return L.commonCancel\n}) { print(L) }\n"
                expected = source.replace(declaration, "").replace("L.commonCancel", "L.common.cancel")
                self.assertEqual(rewrite(source, scan_source(path, source), entries), expected)
                with self.assertRaisesRegex(ValueError, "immutable localization metatype"):
                    scan_source(path, source.replace("let L", "var L"))
                with self.assertRaisesRegex(ValueError, "metatype 'L' escapes"):
                    scan_source(path, source.replace("L.commonCancel", "L"))

    def test_swift_closure_outside_for_keeps_outer_references(self):
        source = """func render(_ models: [Model]) {
    let title = { [labels = models.map { (L: Model) -> String in L.common.cancel }] in labels }
    print(title(), L.common.ok)
}
"""
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["common.cancel", "common.ok"],
        )

    def test_swift_for_loop_preserves_an_outer_local_l(self):
        source = """func render(_ L: Model) {
    for L in L.item.children { print(L.item.label) }
    print(L.item.label)
}
print(L.chat.title)
"""
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["chat.title"],
        )

    def test_swift_closure_capture_list_still_declares_its_parameter(self):
        source = """items.map { [weak self] L in L.item.label }
items.map { [weak self] in L.chat.title }
items.map { [unowned self] (L: Model) in L.item.label }
let visible = L.alert.ok
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(2, "chat.title"), (4, "alert.ok")],
        )

    def test_swift_for_loop_restores_l_across_switch_cases_in_the_sequence(self):
        source = """func render(_ models: [Model?]) {
    for L in models.map({ value in
        switch value {
        case .some(let L) where L.label.count > 0:
            for L in [L.label.count] { print(L) }
            return String(L.label.count)
        default:
            for L in [L.common.cancel] { print(L.utf8.count) }
            return L.common.done
        }
    }) { print(L.utf8.count) }
    print(L.common.ok)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(8, "common.cancel"), (9, "common.done"), (12, "common.ok")],
        )

    def test_swift_for_loop_switch_tuple_binding_stays_in_its_case(self):
        source = """for L in models.filter({ !$0.label.isEmpty }).enumerated().map({ pair in
    switch pair {
    case let (0, L):
        return String(L.label.count)
    default:
        let label = L.common.cancel
        return label + L.common.done
    }
}) { print(L) }
print(L.common.ok)
"""
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["common.cancel", "common.done", "common.ok"],
        )

    def test_swift_switch_pattern_shadows_l_only_in_its_case(self):
        for pattern in (".some(let L)", "let L?", "let .some(L)"):
            with self.subTest(pattern=pattern):
                source = """func render(_ value: Model?, _ other: Model?) {
    switch value {
    case PATTERN where L.item.enabled:
        if case .some = other { print(L.item.label) }
        switch other {
        case .some(let L): print(L.item.label)
        default: print(L.item.label)
        }
    case .none: print(L.common.cancel)
    default: print(L.common.done)
    }
    print(L.chat.title)
}
""".replace("PATTERN", pattern)
                self.assertEqual(
                    [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
                    [(9, "common.cancel"), (10, "common.done"), (12, "chat.title")],
                )

    def test_swift_switch_restores_l_after_local_declarations_and_nested_cases(self):
        source = """func render(_ mode: Int, _ local: Model, _ value: Model?) {
    switch mode {
    case 0:
        let L = local
        print(L.item.label)
        _ = "if"
    case 1:
        if case .some(let L) = value { print(L.item.label) }
        print(L.common.cancel)
    default:
        switch value {
        case .some(let L): print(L.item.label)
        default: print(L.common.done)
        }
        print(L.chat.title)
    }
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(9, "common.cancel"), (13, "common.done"), (15, "chat.title")],
        )

    def test_swift_switch_distinguishes_bindings_from_labels_and_member_access(self):
        source = """switch item {
case let .label(L: value): print(value, L.common.cancel)
case let .named(value: L) where L.item.kind == .default: print(L.item.label)
case let .pair(L.common.cancel, L): print(L.item.label)
case .other(let L, L.common.done): print(L.item.label)
default: print(L.common.done)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(2, "common.cancel"), (4, "common.cancel"), (5, "common.done"), (6, "common.done")],
        )

    def test_swift_case_pattern_binding_shadows_l_only_inside_the_block(self):
        source = """func render(_ x: Model?) {
    if case .some(let L) = x { print(L.item.label) }
    while case .some(let L) = x { print(L.item.label) }
    print(L.chat.title)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(4, "chat.title")],
        )

    def test_metatype_alias_removal_requires_all_uses(self):
        path = Path("Swift.swift")
        start = "func text() -> String {\n    let s = Localization.strings()\n"
        source = start + "    return s.alertOK\n}\n"
        references = scan_source(path, source)
        entries = {"alertOK": SimpleNamespace(typed="alert.ok", params=[])}
        self.assertEqual(rewrite(source, references, entries), "func text() -> String {\n    return L.alert.ok\n}\n")
        with self.assertRaisesRegex(ValueError, r"Swift.swift:4: localization metatype 's' escapes"):
            scan_source(path, start + "    print(s.alertOK)\n    return render(s)\n}\n")
        source = "let L = L10n.self // Retained\nlet title = L.alertOK\n"
        references = scan_source(path, source)
        self.assertEqual(rewrite(source, references, entries), "// Retained\nlet title = L.alert.ok\n")

    def test_loom_static_key_forms(self):
        source = '''title "Telegram.LegacyController"
meta done = "Navigation.Done"
let key = condition == "literal" ? "Inbox.First" : "Inbox.Second"
Column {
    Text(l10n(key))
    Text(l10nPlural("Inbox." + "Unread", count))
    Text(l10nPlural("Inbox.Existing_other", count))
    Text(tr(["a": "Inbox.ChoiceA", "b": "Inbox.ChoiceB"][choice]))
    Text(tr(concat("Inbox.Prefix", state.id)))
    Text("l10n(quoted)")
}
'''
        references = scan_source(Path("view.loom"), source)
        self.assertEqual(
            [(ref.line, ref.spelling, ref.required) for ref in references],
            [
                (1, "Telegram.LegacyController", False), (2, "Navigation.Done", True),
                (3, "Inbox.First", True), (3, "Inbox.Second", True),
                (6, "Inbox.Unread_other", True), (7, "Inbox.Existing_other", True),
                (8, "Inbox.ChoiceA", True), (8, "Inbox.ChoiceB", True),
            ],
        )

    def test_loom_key_choices_keep_literal_prefixes_and_suffixes(self):
        source = '''Text(l10n("Inbox." + (isNew ? "New" : "Old") + ".Title"))
Text(l10nPlural((isNew ? "New" : "Old") + ".Count", count))
Text(l10n("Inbox." + state.id))
let action = active ? "Disable" : "Enable"
Text(l10n("Button." + action + ".Title"))
'''
        references = scan_source(Path("view.loom"), source)
        self.assertEqual([(ref.line, ref.spelling) for ref in references], [
            (1, "Inbox.New.Title"), (1, "Inbox.Old.Title"),
            (2, "New.Count_other"), (2, "Old.Count_other"),
            (4, "Button.Disable.Title"), (4, "Button.Enable.Title"),
        ])

    def test_loom_optional_chain_does_not_start_a_key_choice(self):
        source = '''Text(l10n(data?.broadcast == true ? "Approve.Channel" : "Approve.Group"))
Text(tr(flag ? model?.title ?? "Title.Fallback" : "Title.Other"))
host?.l10n("Not.A.Lookup")
'''
        references = scan_source(Path("view.loom"), source)
        self.assertEqual([(ref.line, ref.spelling) for ref in references], [
            (1, "Approve.Channel"), (1, "Approve.Group"),
            (2, "Title.Fallback"), (2, "Title.Other"),
        ])

    def test_loom_multiline_key_binding_stops_at_the_next_statement(self):
        source = '''let key = running ? "Task.Running"
    : failed ? "Task.Failed" :
      "Task.Done"
let other = "Unrelated.Title"
Text(l10n(key))
'''
        references = scan_source(Path("view.loom"), source)
        self.assertEqual([(ref.line, ref.spelling) for ref in references], [
            (1, "Task.Running"), (2, "Task.Failed"), (3, "Task.Done"),
        ])

    def test_loom_coalescing_preserves_local_choices_and_the_fallback(self):
        source = '''let key = ["limit": "Error.Limit",
           "admin": "Error.Admin"][reason]
Text(l10n(key ?? "Error.Generic"))
Column {
    let key = state.dynamic
    Text(l10n(key ?? "Error.Other"))
}
'''
        references = scan_source(Path("view.loom"), source)
        self.assertEqual([(ref.line, ref.spelling) for ref in references], [
            (1, "Error.Limit"), (2, "Error.Admin"), (3, "Error.Generic"), (6, "Error.Other"),
        ])

    def test_loom_key_expressions_keep_earlier_bindings(self):
        source = '''let action = enabled ? "Disable" : "Enable"
let label = "Button." + action
let key = ["button": label, "link": label][kind] ?? "Button.Default"
Text(l10n(key))
Column {
    let action = state.dynamic
    let dynamic = "Button." + action
    Text(l10n(dynamic))
}
let title = compact ? "Compact" : action
Text(l10nPlural("Menu." + title, count))
'''
        references = scan_source(Path("view.loom"), source)
        self.assertEqual([(ref.line, ref.spelling) for ref in references], [
            (1, "Button.Disable"), (1, "Menu.Disable_other"),
            (1, "Button.Enable"), (1, "Menu.Enable_other"),
            (3, "Button.Default"), (10, "Menu.Compact_other"),
        ])

    def test_loom_metadata_keys_are_localized(self):
        source = '''meta button = "Example.Button"
meta cancelButton = "Example.Cancel"
meta done = "Example.Done"
meta subtitle = "Example.Subtitle"
meta assistantTitle = "Example.Assistant"
meta assistantTitle = "Telegram.Legacy"
meta analytics = "app.example"
meta subtitleState = "subtitleText"
'''
        self.assertEqual(
            [(ref.line, ref.spelling, ref.required) for ref in scan_source(Path("view.loom"), source)],
            [
                (1, "Example.Button", True), (2, "Example.Cancel", True), (3, "Example.Done", True),
                (4, "Example.Subtitle", True), (5, "Example.Assistant", True), (6, "Telegram.Legacy", False),
            ],
        )
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("view.loom"), 'meta cancelButton = "Modal.Cancel"\n')],
            [(1, "Modal.Cancel")],
        )

    def test_manifest_owns_swift_and_loom_resources(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            package = root / "packages/Fixture"
            target = package / "Custom"
            target.mkdir(parents=True)
            (target / "Loom").mkdir()
            for name in ("Included.swift", "Excluded.swift", "Extra.swift", "Strings+Fixture.swift", "Loom/view.loom", "Loom/view.test.loom"):
                (target / name).touch()
            (package / "Package.swift").write_text(
                'let package = Package(name: "Fixture", targets: [\n'
                '  .target(name: "Fixture", path: "Custom", exclude: ["Excluded.swift", "Loom"],\n'
                '    sources: ["Included.swift", "Excluded.swift", "Strings+Fixture.swift"],\n'
                '    plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")])\n'
                '])\n',
                encoding="utf-8",
            )
            targets = find_targets(root)
            self.assertEqual(len(targets), 1)
            self.assertTrue(targets[0].explicit_sources)
            self.assertEqual([file.relative_to(target).as_posix() for file in targets[0].sources], ["Included.swift", "Loom/view.loom"])

    def test_loom_raw_and_escaped_keys_follow_loom_lexer(self):
        source = r'''Text(l10n("""Real.Key"""))
Text(l10n("Real.\u{004B}ey"))
Text(l10n("Real.\rBack"))
'''
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("view.loom"), source)],
            [(1, "Real.Key"), (2, "Real.u{004B}ey"), (3, "Real.rBack")],
        )

    def test_swift_bare_regex_literals_are_not_localization_references(self):
        source = r'''let pattern = /strings().chatTitle/
let match = text.firstMatch(of: /L.chat.title/)
let mixed = "\(a / b)" + "\(c / d)" + L.chat.title
let ratio = a / b / c
let half = width / 2 + total / 4
let visible = L.alert.ok
'''
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(3, "chat.title"), (6, "alert.ok")],
        )

    def test_swift_bare_regex_literals_inside_interpolation(self) -> None:
        source = r"""let regex = "\(/L.chat.title/)"
let escaped = "\(/L.chat.title\/L.alert.title\ /)"
let nested = "\(String(describing: /((L.chat.title))[)]/)) \(L.alert.ok)"
let raw = #"\#(/L.chat.title/)\#(L.alert.ok)"#
let nearby = L.chat.title
let nestedClass = /[[a])]+L.chat.title/
let conditional = "\(ready ? /L.chat.title/ : /L.alert.title/)\(L.alert.ok)"
let cast = "\(/L.chat.title/as Any)"
let typeCheck = "\(/L.chat.title/is Any)"
let called = "\(/L.chat.title/(2))"
let comma = "\(/,L.chat.title/)"
"""
        references = scan_source(Path("Swift.swift"), source)
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in references],
            [(3, "alert.ok"), (4, "alert.ok"), (5, "chat.title"), (7, "alert.ok")],
        )

    def test_swift_interpolation_keeps_division(self) -> None:
        source = r"""let adjacent = "\(a / b)\(L.chat.count / d)\(L.alert.ok)"
let operatorValue = "\(run(/, L.chat.count / 2))"
let adjacentOperator = "\(run(/, 1))\(L.chat.count/2)"
let tight = "\(run(/, L.chat.count/2))"
let tightParenthesized = "\(run(/, (L.chat.count)/2))"
let tightIdentifier = "\(run(/, L.chat.count/divisor))"
"""
        references = scan_source(Path("Swift.swift"), source)
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in references],
            [
                (1, "chat.count"),
                (1, "alert.ok"),
                (2, "chat.count"),
                (3, "chat.count"),
                (4, "chat.count"),
                (5, "chat.count"),
                (6, "chat.count"),
            ],
        )

    def test_swift_multiline_string_keys_are_static_strings(self):
        source = r'''let key = translate(key: """Some.Key""", [])
let dynamic = translate(key: """Another.\(name)""", [])
'''
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(1, "Some.Key")],
        )

    def test_direct_swift_calls_with_injected_language_use_fixture_catalog(self):
        source = '''let fixture = translate(key: "Test.Missing", hash: nil, [], language: french)
let normal = Localization.translate(key: "App.Present", [])
'''
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(2, "App.Present")],
        )

    def test_manifest_keeps_handwritten_strings_prefixed_sources(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            package = root / "packages/Fixture"
            target = package / "Sources/Fixture"
            target.mkdir(parents=True)
            for name in ("Included.swift", "Strings+Fixture.swift", "Strings+Display.swift"):
                (target / name).write_text("let title = L.fixture.title\n", encoding="utf-8")
            (package / "Package.swift").write_text(
                'let package = Package(name: "Fixture", targets: [\n'
                '  .target(name: "Fixture")\n'
                '])\n',
                encoding="utf-8",
            )
            targets = find_targets(root)
            self.assertEqual(len(targets), 1)
            self.assertEqual(
                [file.name for file in targets[0].sources],
                ["Included.swift", "Strings+Display.swift"],
            )

    def test_xcode_discovery_keeps_handwritten_strings_prefixed_sources(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            target = root / "Telegram-Mac"
            target.mkdir(parents=True)
            for name in ("Strings+Telegram.swift", "Strings+Display.swift"):
                (target / name).write_text("let title = L.telegram.title\n", encoding="utf-8")
            project = root / "Telegram.xcodeproj"
            project.mkdir(parents=True)
            (project / "project.pbxproj").write_text('''
// !$*UTF8*$!
{
	objects = {
		AA0000000000000000000001 /* Telegram */ = {
			isa = PBXNativeTarget;
			buildPhases = (
				AA0000000000000000000002 /* Sources */,
			);
			name = Telegram;
		};
		AA0000000000000000000002 /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			files = (
				AA0000000000000000000003 /* Strings+Telegram.swift in Sources */,
				AA0000000000000000000004 /* Strings+Display.swift in Sources */,
			);
		};
		AA0000000000000000000003 /* Strings+Telegram.swift in Sources */ = {
			isa = PBXBuildFile;
			fileRef = AA0000000000000000000005 /* Strings+Telegram.swift */;
		};
		AA0000000000000000000004 /* Strings+Display.swift in Sources */ = {
			isa = PBXBuildFile;
			fileRef = AA0000000000000000000006 /* Strings+Display.swift */;
		};
		AA0000000000000000000005 /* Strings+Telegram.swift */ = {
			isa = PBXFileReference;
			path = "Strings+Telegram.swift";
			sourceTree = "<group>";
		};
		AA0000000000000000000006 /* Strings+Display.swift */ = {
			isa = PBXFileReference;
			path = "Strings+Display.swift";
			sourceTree = "<group>";
		};
		AA0000000000000000000007 /* Telegram-Mac */ = {
			isa = PBXGroup;
			children = (
				AA0000000000000000000005 /* Strings+Telegram.swift */,
				AA0000000000000000000006 /* Strings+Display.swift */,
			);
			path = "Telegram-Mac";
			sourceTree = "<group>";
		};
		AA0000000000000000000008 = {
			isa = PBXGroup;
			children = (
				AA0000000000000000000007 /* Telegram-Mac */,
			);
			sourceTree = "<group>";
		};
	};
	rootObject = AA0000000000000000000008;
}
''', encoding="utf-8")
            targets = find_targets(root)
            self.assertEqual(len(targets), 1)
            self.assertEqual([file.name for file in targets[0].sources], ["Strings+Display.swift"])

    def test_xcode_project_naming_a_missing_object_is_reported(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            target = root / "Telegram-Mac"
            target.mkdir(parents=True)
            (target / "Title.swift").write_text("let title = L.telegram.title\n", encoding="utf-8")
            project = root / "Telegram.xcodeproj"
            project.mkdir(parents=True)
            native_target = '''
		AA0000000000000000000001 /* Telegram */ = {
			isa = PBXNativeTarget;
			buildPhases = (
				AA0000000000000000000002 /* Sources */,
			);
			name = Telegram;
		};
'''
            sources_phase = '''
		AA0000000000000000000002 /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			files = (
				AA0000000000000000000003 /* Title.swift in Sources */,
			);
		};
'''
            build_file = '''
		AA0000000000000000000003 /* Title.swift in Sources */ = {
			isa = PBXBuildFile;
			fileRef = AA0000000000000000000005 /* Title.swift */;
		};
'''
            for objects, missing in (
                (native_target, "AA0000000000000000000002"),
                (native_target + sources_phase, "AA0000000000000000000003"),
                (native_target + sources_phase + build_file, "AA0000000000000000000005"),
            ):
                with self.subTest(missing=missing):
                    (project / "project.pbxproj").write_text(objects, encoding="utf-8")
                    with self.assertRaises(ValueError) as raised:
                        find_targets(root)
                    self.assertEqual(str(raised.exception), f"Telegram.xcodeproj/project.pbxproj: no object {missing}")

    def test_xcode_group_cycles_are_reported(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            project = root / "Telegram.xcodeproj/project.pbxproj"
            project.parent.mkdir()
            file_ref = "AA0000000000000000000004"
            group_a = "AA0000000000000000000005"
            group_b = "AA0000000000000000000006"
            sources = f'''
		AA0000000000000000000001 = {{
			isa = PBXNativeTarget;
			name = Telegram;
			buildPhases = (AA0000000000000000000002,);
		}};
		AA0000000000000000000002 = {{ isa = PBXSourcesBuildPhase; files = (AA0000000000000000000003,); }};
		AA0000000000000000000003 = {{ isa = PBXBuildFile; fileRef = {file_ref}; }};
		{file_ref} = {{ isa = PBXFileReference; path = Title.swift; sourceTree = "<group>"; }};
'''

            def group(identifier, *children):
                entries = ",\n".join(children)
                return f'\t\t{identifier} = {{ isa = PBXGroup; children = ({entries},); sourceTree = "<group>"; }};\n'

            for name, groups in (
                ("self", group(group_a, file_ref, group_a)),
                ("pair", group(group_a, file_ref, group_b) + group(group_b, group_a)),
            ):
                with self.subTest(cycle=name):
                    project.write_text(sources + groups, encoding="utf-8")
                    with self.assertRaises(ValueError) as raised:
                        find_targets(root)
                    self.assertEqual(str(raised.exception), f"Telegram.xcodeproj/project.pbxproj: group cycle at {group_a}")

    def test_swift_multiline_key(self):
        source = 'translate(key: """\n    A.B\n    """)'
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["A.B"],
        )

    def test_optional_chain_ternary(self):
        source = 'translate(key: user?.ok == true ? "A" : "B")'
        self.assertEqual(
            [ref.spelling for ref in scan_source(Path("Swift.swift"), source)],
            ["A", "B"],
        )

    def test_cr_line_comment(self):
        source = "// note\rlet x = L.foo.bar"
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(2, "foo.bar")],
        )


if __name__ == "__main__":
    unittest.main()
