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

    def test_if_let_l_shadows_only_inside_the_body(self):
        source = """func demo(_ x: Int?) {
    if let L = x { use(L.demo.title) }
    use(L.demo.subtitle)
}
func again(_ x: Int?) {
    if let L = x, x > 0 {
        use(L.inner.value)
    }
    use(L.outer.value)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(3, "demo.subtitle"), (9, "outer.value")],
        )

    def test_while_let_l_shadows_only_inside_the_body(self):
        source = """func demo(_ x: Int?) {
    while let L = x { use(L.demo.title) }
    use(L.demo.subtitle)
}
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(3, "demo.subtitle")],
        )

    def test_guard_let_l_keeps_shadowing_the_enclosing_scope(self):
        source = """func demo(_ x: Int?) {
    guard let L = x else { return }
    use(L.demo.title)
}
let visible = L.alert.ok
"""
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(5, "alert.ok")],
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
'''
        references = scan_source(Path("view.loom"), source)
        self.assertEqual([(ref.line, ref.spelling) for ref in references], [
            (1, "Inbox.New.Title"), (1, "Inbox.Old.Title"),
            (2, "New.Count_other"), (2, "Old.Count_other"),
        ])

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

    def test_direct_swift_calls_with_injected_language_use_fixture_catalog(self):
        source = '''let fixture = translate(key: "Test.Missing", hash: nil, [], language: french)
let normal = Localization.translate(key: "App.Present", [])
'''
        self.assertEqual(
            [(ref.line, ref.spelling) for ref in scan_source(Path("Swift.swift"), source)],
            [(2, "App.Present")],
        )


if __name__ == "__main__":
    unittest.main()
