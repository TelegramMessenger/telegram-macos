import contextlib
import importlib.machinery
import importlib.util
import io
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
import sys

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True

loader = importlib.machinery.SourceFileLoader("lint_skin_coverage", str(TOOLS / "lint-skin-coverage"))
spec = importlib.util.spec_from_loader("lint_skin_coverage", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

PRELUDE = """let pageInset = 20
component Card() { VStack(spacing: 0) { content }.background(.card).cornerRadius(10) }
component RowTitle(text) { Text(text).font(.row).color(.text) }
component Badge(text) { Text(text).font(.caption).color(.white).background(.accent).cornerRadius(9) }
"""

CONTRACTS = {"version": 1, "contracts": {"Badge": {"family": "feedback", "version": 1}}}

SCREEN = '''meta modalWidth = 380
import lib
import parts from "./feature.parts.loom"
import "./feature.shared.loom"
enum Face { duck, sparkle }
state items = [] from lib.items()
state open = false
let title = "Rect() and Text(\\"x\\") in a \\(count(items) > 0 ? "(list)" : "") string"
let raw = """
Image("not a view")
"""
func label(item) = item.title + "50%"
func pick(item) {
    if item.on { open = true }
}
on tap(id) {
    emit("open", id)
}
// Rect().fill(.red)
/* Text("commented").font(.title) */
component LocalPill(text) {
    Text(text).font(.caption).color(.accent).padding(h: 8).background("accent@0.1").cornerRadius(10)
}
VStack(spacing: 0) {
    Card {
        RowTitle(text: title)
        LocalPill(text: "new")
        parts.Strip(items: items)
        SharedRow()
    }
    let tint = theme().color
    if open {
        Button("Done") { emit("done") }.glass()
    } else if count(items) > 0 {
        for item, index in items key item.id {
            Text(label(item)).color(index == 0 ? "accent" : "text")
        }.animation(.spring)
    } else {
        Image("empty").mask { Circle().fill(.white) }
    }
    Badge(text: "3")
    Spacer().frame(height: pageInset)
}.background(.background).onTap { open = !open }
'''

PARTS = '''component Strip(items) { HStack(spacing: 4) { Rect().fill(.separator).frame(height: 1) } }
'''

SHARED = '''component SharedRow() { HStack(spacing: 0) { Text("shared") } }
'''


class Repo:
    def __init__(self, test):
        temporary = tempfile.TemporaryDirectory()
        test.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        (self.root / "tools").mkdir()
        self.write(lint.PRELUDE, PRELUDE)

    def write(self, relative, text):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text if isinstance(text, str) else json.dumps(text))

    def screen(self, name, text, package="FeatureUI"):
        self.write(f"packages/{package}/Sources/{package}/Loom/{name}.loom", text)

    def run(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = lint.main(["--root", str(self.root), *args])
        return code, out.getvalue()

    def counts(self):
        code, out = self.run("--update-baseline", "--json", "--inventory")
        return json.loads(out)

    def baseline(self):
        return json.loads((self.root / lint.BASELINE).read_text())


class LexerTests(unittest.TestCase):
    def test_strings_comments_and_percent_literals(self):
        tokens = lint.lex('Text("a \\(f("(")) b") // Rect()\n/* Image() */ x = 50%\n y = 5%"" """\nRect()\n"""')
        kinds = [(kind, value) for kind, value, _ in tokens]
        self.assertEqual(kinds[:4], [("id", "Text"), ("sym", "("), ("str", 'a \\(f("(")) b'), ("sym", ")")])
        self.assertIn(("str", "50%"), kinds)
        self.assertIn(("num", "5"), kinds)
        self.assertNotIn(("id", "Rect"), kinds)
        self.assertNotIn(("id", "Image"), kinds)
        self.assertEqual(kinds[-1][0], "eof")

    def test_unterminated_string_is_an_error(self):
        with self.assertRaises(lint.LoomSyntaxError):
            lint.lex('Text("open')


class ParserTests(unittest.TestCase):
    def test_views_modifiers_and_components(self):
        parsed = lint.parse_text(SCREEN)
        calls = [name for name, _, _ in parsed.calls]
        self.assertEqual(calls, ["Text", "VStack", "Card", "RowTitle", "LocalPill", "parts.Strip", "SharedRow", "Button", "Text", "Image",
                                 "Circle", "Badge", "Spacer"])
        modifiers = [name for name, _, _ in parsed.modifiers]
        self.assertEqual(modifiers, ["font", "color", "padding", "background", "cornerRadius", "glass", "color", "animation", "mask", "fill",
                                     "frame", "background", "onTap"])
        self.assertEqual(set(parsed.components), {"LocalPill"})
        self.assertEqual(parsed.aliases, {"parts": "./feature.parts.loom"})
        owners = {name: component for name, _, component in parsed.calls}
        self.assertEqual(owners["LocalPill"], None)
        self.assertEqual([component for name, _, component in parsed.calls if name == "Text"], ["LocalPill", None])

    def test_syntax_errors_fall_back_to_tokens(self):
        repo = Repo(self)
        repo.screen("feature.broken", 'VStack { Text("a").font(.row) ) Rect().fill(.red)\n')
        data = repo.counts()
        self.assertEqual(data["parse_failures"], ["packages/FeatureUI/Sources/FeatureUI/Loom/feature.broken.loom"])
        self.assertEqual(data["kinds"]["drawing"], 2)


class ScanTests(unittest.TestCase):
    def test_host_module_and_relative_import_use_the_same_document_key(self):
        repo = Repo(self)
        path = f"{lint.HOST_MODULES}/parts.loom"
        repo.write(path, PARTS)
        self.assertEqual(lint.host_module_paths(repo.root), [path])
        self.assertEqual(lint.module_target("main.loom", "telegram:parts"), path)
        self.assertEqual(lint.module_target(f"{lint.HOST_MODULES}/main.loom", "./parts.loom"), path)

    def test_inherited_contract_and_literal_variant(self):
        repo = Repo(self)
        repo.write(lint.CONTRACTS, {"contracts": {
            "Badge": {"parameters": ["text", 'variant = "count"'], "allowedValues": {"variant": ["count", "tag"]}},
            "Tag": {"parameters": ["text"], "base": "Badge", "variant": "tag"}
        }})
        repo.screen("feature.main", 'Tag(text: "New")\nBadge(text: upper("x"), variant: .count)')
        inventory = repo.counts()["inventory"]
        self.assertEqual(inventory["bases"], {"Tag": "Badge"})
        self.assertEqual(inventory["component_usage"]["Tag"]["kind"], "contract")
        repo.screen("feature.main", 'Badge(text: "x", variant: .invalid)')
        self.assertIn("unknown Badge variant invalid", repo.run("--ci")[1])


    def test_counts_raw_uses_outside_prelude_contracts_and_tests(self):
        repo = Repo(self)
        repo.write(lint.CONTRACTS, CONTRACTS)
        repo.screen("feature.main", SCREEN)
        repo.screen("feature.parts", PARTS)
        repo.screen("feature.shared", SHARED)
        repo.screen("feature.main.test", 'Rect().fill(.red)\n')
        repo.screen("feature.main.mock", 'Rect().fill(.red)\n')
        repo.write("packages/FeatureUI/Sources/FeatureUI/Other/feature.extra.loom", 'Rect().fill(.red)\n')
        repo.write("skins/desktop-base/components/Badge.loom", 'Rect().fill(.red)\n')
        data = repo.counts()
        self.assertEqual(data["documents"], 3)
        self.assertEqual(data["kinds"], {"drawing": 6, "controls": 1, "color": 6, "font": 1, "shape": 3})
        inventory = data["inventory"]
        self.assertEqual(inventory["parse_failures"], {})
        self.assertEqual(inventory["contracts"], ["Badge"])
        self.assertEqual(inventory["component_usage"]["Card"], {"kind": "prelude", "calls": 1, "documents": 1})
        self.assertEqual(inventory["component_usage"]["parts.Strip"]["kind"], "module")
        self.assertEqual(inventory["component_usage"]["SharedRow"]["kind"], "module")
        self.assertEqual(inventory["component_usage"]["Badge"]["kind"], "contract")
        self.assertEqual(inventory["unused_prelude"], [])
        self.assertEqual(inventory["unknown_calls"], {})
        main = inventory["per_document"]["packages/FeatureUI/Sources/FeatureUI/Loom/feature.main.loom"]
        self.assertEqual(main["raw"], {"drawing": 4, "controls": 1, "color": 5, "font": 1, "shape": 3})
        self.assertEqual(main["calls"], {"layout": 2, "prelude": 2, "local": 1, "module": 2, "drawing": 4, "controls": 1, "contract": 1})
        self.assertEqual(data["shadowed_contracts"], [])

    def test_a_core_document_may_not_define_a_contract(self):
        repo = Repo(self)
        repo.write(lint.CONTRACTS, CONTRACTS)
        repo.screen("feature.main", 'component Badge(text) { Text(text).background(.red) }\nBadge(text: "1")\n')
        data = repo.counts()
        self.assertEqual(data["kinds"]["drawing"], 1)
        self.assertEqual(data["shadowed_contracts"], [{"path": "packages/FeatureUI/Sources/FeatureUI/Loom/feature.main.loom", "line": 1,
                                                       "name": "Badge"}])
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("feature.main.loom:1: component Badge", out)
        self.assertEqual(repo.run("--accept-growth")[0], 1)
        self.assertEqual(repo.run("--ci")[0], 1)

    def test_without_contracts_every_component_is_local(self):
        repo = Repo(self)
        repo.screen("feature.main", SCREEN)
        data = repo.counts()
        self.assertEqual(data["kinds"]["drawing"], 4)
        self.assertEqual(data["kinds"]["color"], 5)
        self.assertEqual(data["inventory"]["unknown_calls"], {"SharedRow": 1, "parts.Strip": 1})


class BaselineTests(unittest.TestCase):
    def test_growth_outside_done_waves_warns_and_passes(self):
        repo = Repo(self)
        repo.screen("feature.main", SCREEN)
        self.assertEqual(repo.run("--update-baseline")[0], 0)
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertNotIn("Warning", out)
        repo.screen("feature.more", 'VStack(spacing: 0) { Card { RowTitle(text: "ok") } }\n')
        self.assertEqual(repo.run("--ci")[0], 0)
        repo.screen("feature.more", 'VStack(spacing: 0) { Text("raw").font(.title) }\n')
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertIn("Warning: raw visual markup grew", out)
        self.assertIn("feature.more.loom: drawing 1 use, ceiling 0", out)
        self.assertIn("feature.more.loom:1: Text", out)
        self.assertIn("feature.more.loom: font 1 use, ceiling 0", out)
        self.assertIn(lint.PLAN, out)
        self.assertIn("--accept-growth", out)
        self.assertIn("skin coverage ok (2 growth warnings)", out)
        code, out = repo.run("--ci", "--json")
        self.assertEqual(code, 0)
        data = json.loads(out)
        self.assertEqual([(e["kind"], e["uses"], e["ceiling"]) for e in data["growth_warnings"]], [("drawing", 1, 0), ("font", 1, 0)])
        self.assertEqual(data["new"], data["growth_warnings"])

    def test_update_only_lowers_and_accept_new_never_grows(self):
        repo = Repo(self)
        repo.screen("feature.main", SCREEN)
        repo.run("--update-baseline")
        repo.screen("feature.more", 'Text("raw")\n')
        repo.run("--update-baseline")
        self.assertNotIn("packages/FeatureUI/Sources/FeatureUI/Loom/feature.more.loom", repo.baseline()["files"])
        code, out = repo.run("--update-baseline", "--accept-new")
        self.assertEqual(code, 1)
        self.assertIn("drawing 4 -> 5", out)
        self.assertIn("--accept-growth", out)
        self.assertNotIn("packages/FeatureUI/Sources/FeatureUI/Loom/feature.more.loom", repo.baseline()["files"])
        (repo.root / "packages/FeatureUI/Sources/FeatureUI/Loom/feature.more.loom").unlink()
        main = repo.root / "packages/FeatureUI/Sources/FeatureUI/Loom/feature.main.loom"
        main.rename(main.with_name("feature.renamed.loom"))
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertIn("feature.renamed.loom: drawing 4 uses, ceiling 0", out)
        self.assertEqual(repo.run("--update-baseline", "--accept-new")[0], 0)
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertNotIn("Warning", out)

    def test_accept_growth_raises_ceilings_and_prints_them(self):
        repo = Repo(self)
        repo.screen("feature.main", SCREEN)
        repo.run("--update-baseline")
        repo.screen("feature.more", 'Text("raw").font(.title)\n')
        repo.screen("feature.main", 'VStack(spacing: 0) { Card { RowTitle(text: "ok") } }\n')
        code, out = repo.run("--accept-growth")
        self.assertEqual(code, 0)
        self.assertIn("--accept-growth raised 2 ceilings", out)
        self.assertIn("feature.more.loom: drawing 0 -> 1", out)
        self.assertIn("feature.more.loom: font 0 -> 1", out)
        self.assertNotIn("totals: ", out)
        self.assertNotIn("Warning", out)
        more = "packages/FeatureUI/Sources/FeatureUI/Loom/feature.more.loom"
        self.assertEqual(repo.baseline()["files"], {more: {"drawing": 1, "font": 1}})
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertIn("skin coverage ok\n", out)
        repo.screen("feature.more", 'Text("raw").font(.title).color(.red)\n')
        code, out = repo.run("--accept-growth")
        self.assertEqual(code, 0)
        self.assertIn("--accept-growth raised 1 ceiling", out)
        self.assertIn("feature.more.loom: color 0 -> 1", out)
        self.assertIn("totals: color 0 -> 1", out)
        repo.screen("feature.more", 'Text("raw").font(.title).color(.red).cornerRadius(4)\n')
        code, out = repo.run("--accept-growth", "--json")
        self.assertEqual(code, 0)
        self.assertEqual([(e["path"], e["kind"], e["ceiling"], e["uses"]) for e in json.loads(out)["raised"]], [(more, "shape", 0, 1)])
        repo.screen("feature.more", 'Text("raw").font(.title).color(.red).cornerRadius(4).border(1)\n')
        repo.run("--update-baseline")
        self.assertEqual(repo.baseline()["files"][more]["shape"], 1)

    def test_fewer_uses_ask_to_lower_the_ceiling(self):
        repo = Repo(self)
        repo.screen("feature.main", SCREEN)
        repo.run("--update-baseline")
        repo.screen("feature.main", 'VStack(spacing: 0) { Card { RowTitle(text: "ok") } }\n')
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertIn("fewer than the baseline", out)

    def test_hand_edited_totals_are_rejected(self):
        repo = Repo(self)
        repo.screen("feature.main", SCREEN)
        repo.run("--update-baseline")
        data = repo.baseline()
        data["files"]["packages/FeatureUI/Sources/FeatureUI/Loom/feature.main.loom"]["drawing"] = 9
        repo.write(lint.BASELINE, data)
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("don't add up", out)

    def test_missing_baseline_is_an_error(self):
        repo = Repo(self)
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("is missing", out)

    def test_missing_prelude_is_named_by_its_repository_path(self):
        repo = Repo(self)
        (repo.root / lint.PRELUDE).unlink()
        for args in (("--ci",), ("--update-baseline",)):
            code, out = repo.run(*args)
            self.assertEqual(code, 1)
            self.assertEqual(out, f"error: {lint.PRELUDE} is missing\n")
        self.assertFalse((repo.root / lint.BASELINE).exists())


class WaveTests(unittest.TestCase):
    def waves(self, done):
        return {"waves": [{"id": "feature", "title": "Feature", "done": done, "match": ["FeatureUI/"]},
                          {"id": "rest", "title": "Rest", "done": False, "match": [""]}]}

    def test_table_assigns_each_document_to_its_first_wave(self):
        repo = Repo(self)
        repo.write(lint.WAVES, self.waves(False))
        repo.screen("feature.main", SCREEN)
        repo.screen("other.main", 'Text("x")\n', package="OtherUI")
        data = repo.counts()
        waves = {row["id"]: (row["documents"], row["total"]) for row in data["waves"]}
        self.assertEqual(waves, {"feature": (1, 14), "rest": (1, 1)})

    def test_a_done_wave_fails_on_any_raw_use(self):
        repo = Repo(self)
        repo.write(lint.WAVES, self.waves(True))
        repo.screen("feature.main", 'VStack(spacing: 0) { Card { RowTitle(text: "ok") } }\n')
        repo.run("--update-baseline")
        self.assertEqual(repo.run("--ci")[0], 0)
        repo.write(lint.BASELINE, {"total": 1, "kinds": {"drawing": 1, "controls": 0, "color": 0, "font": 0, "shape": 0},
                                   "files": {"packages/FeatureUI/Sources/FeatureUI/Loom/feature.main.loom": {"drawing": 1}}})
        repo.screen("feature.main", 'Text("raw")\n')
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("wave marked done", out)

    def test_a_done_wave_fails_while_growth_elsewhere_only_warns(self):
        repo = Repo(self)
        repo.write(lint.WAVES, self.waves(True))
        repo.screen("feature.main", 'VStack(spacing: 0) { Card { RowTitle(text: "ok") } }\n')
        repo.screen("other.main", 'Text("x")\n', package="OtherUI")
        repo.run("--update-baseline")
        repo.screen("other.main", 'Text("x")\nText("y").font(.title)\n', package="OtherUI")
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertIn("other.main.loom: drawing 2 uses, ceiling 1", out)
        repo.screen("feature.main", 'Text("raw")\n')
        code, out = repo.run("--ci", "--json")
        self.assertEqual(code, 1)
        data = json.loads(out)
        self.assertEqual([u["path"].rsplit("/", 1)[-1] for u in data["done_violations"]], ["feature.main.loom"])
        self.assertEqual({e["path"].rsplit("/", 1)[-1] for e in data["growth_warnings"]}, {"other.main.loom"})
        self.assertIn("feature.main.loom", {e["path"].rsplit("/", 1)[-1] for e in data["new"]})
        self.assertEqual(repo.run("--accept-growth")[0], 1)
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("feature.main.loom:1: Text", out)
        self.assertNotIn("Warning", out)

    def test_rejects_a_bad_pattern(self):
        repo = Repo(self)
        repo.write(lint.WAVES, {"waves": [{"id": "x", "title": "X", "match": ["("]}]})
        repo.write(lint.BASELINE, {"total": 0, "kinds": {kind: 0 for kind in lint.KINDS}, "files": {}})
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("error:", out)


class RepositoryTests(unittest.TestCase):
    def test_contract_tree_checks_every_edge(self):
        base = {"parameters": ["title", 'variant = "primary"'], "allowedValues": {"variant": ["primary", "inline"]}}
        child = {"base": "Button", "parameters": ["label"], "map": {"label": "title"}, "variant": "inline"}
        entries = {"Button": base, "InlineButton": child, "SmallButton": {"base": "InlineButton", "parameters": ["label"]}}
        registry = lint.contract_tree["registry"]
        self.assertEqual(registry({"contracts": entries}), entries)
        for error in [{"base": "Unknown"}, {"base": "SmallButton"}, {"protected": True}, {"variant": "large"},
                      {"map": {}}, {"map": {"label": "variant"}}, {"map": {"other": "title"}}]:
            with self.subTest(error=error), self.assertRaises(ValueError):
                registry({"contracts": dict(entries, InlineButton=dict(child, **error))})


    def test_checkout_waves_cover_every_document(self):
        root = str(TOOLS.parent)
        waves = lint.load_waves(root)
        self.assertTrue(waves)
        self.assertEqual(waves[-1]["match"][0].pattern, "")
        for wave in waves:
            self.assertEqual(sum(1 for other in waves if other["id"] == wave["id"]), 1)


from types import SimpleNamespace
from unittest.mock import mock_open, patch


class LintSkinCoverageRegressionTests(unittest.TestCase):
    @staticmethod
    def _load():
        import importlib.machinery, importlib.util
        tool = Path(__file__).resolve().parents[1] / "lint-skin-coverage"
        loader = importlib.machinery.SourceFileLoader("lint_skin_coverage_reg", str(tool))
        spec = importlib.util.spec_from_loader(loader.name, loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
        return mod

    def test_load_waves_rejects_duplicate_ids(self):
        mod = self._load()
        payload = json.dumps({
            "waves": [
                {"id": "w", "title": "A", "match": ["A"]},
                {"id": "w", "title": "B", "match": ["B"]},
            ]
        })
        with patch("builtins.open", mock_open(read_data=payload)):
            with self.assertRaisesRegex(ValueError, "duplicate wave id"):
                mod.load_waves(".")

    def test_module_component_does_not_mark_prelude_used(self):
        mod = self._load()
        result = mod.inventory({
            "documents": {"x": SimpleNamespace(error=None)},
            "calls": {"x": [("Badge", "module")]},
            "uses": [],
            "prelude": {"Badge"},
            "contracts": {},
        })
        self.assertEqual(result["unused_prelude"], ["Badge"])

    def test_commented_component_does_not_block_derived_contract(self):
        mod = self._load()
        source = "/*\ncomponent Badge() {}\n*/\ncomponent Base() {}"
        with patch.object(mod, "read", return_value=source), \
                patch.object(mod, "load_entries", return_value={"Base": {}, "Badge": {"base": "Base"}}):
            prelude = mod.read_prelude("/__mock__")
        self.assertIn("component Badge() { Base() }", prelude)


if __name__ == "__main__":
    unittest.main()
