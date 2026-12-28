import json
import os
import runpy
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch


root = Path(__file__).resolve().parents[2]
pack = runpy.run_path(str(root / "skins/pack.py"))


class ContractCoverageTests(unittest.TestCase):
    def run_probe(self, conditional, status=0):
        report = dict(checked=len(pack["contract_versions"]()), conditional=conditional, passed=status == 0)
        with patch("subprocess.run", return_value=SimpleNamespace(returncode=status, stderr="", stdout=json.dumps(report))):
            return pack["test_contracts"](environment=dict(os.environ, LOOM_BIN="loomc-telegram"))

    def test_regression(self):
        self.assertEqual(self.run_probe({}), [])
        self.assertTrue(self.run_probe({"SettingsScaleSlider": ["event did not fire scalePreview"]}))

    def test_abort(self):
        self.assertTrue(self.run_probe({}, -6))

    def test_catalog(self):
        covered = json.loads((root / "tools/skins/contract-coverage.json").read_text(encoding="utf-8"))
        for skin, issues in covered.items():
            self.assertLessEqual(issues.keys(), pack["contract_versions"]().keys(), skin)

    def test_no_rectangular_hover_on_rounded_or_icon_elements(self):
        style = json.loads((root / "skins/tdesktop/style.json").read_text(encoding="utf-8"))
        tokens = style.get("tokens", {})
        self.assertEqual(tokens.get("buttonHoverFallback"), 0)
        self.assertEqual(tokens.get("buttonFeedback"), 0)
        allowed_rectangular = {"ChatSelectionActions.loom", "GalleryCloseButton.loom", "GlassSegments.loom", "RowSurface.loom"}
        violations = []
        for folder in (root / "skins/tdesktop/components", root / "skins/desktop-base/components"):
            for path in sorted(folder.glob("*.loom")):
                text = path.read_text(encoding="utf-8")
                if "hoverColor(" not in text and "pressColor(" not in text:
                    continue
                if not any(token in text for token in ("Circle(", "Avatar(", "cornerRadius(", "capsule", "Image(", "Icon(", "Svg(", "Path(")):
                    continue
                lines = text.splitlines()
                for index, line in enumerate(lines, 1):
                    if ("hoverColor(" not in line and "pressColor(" not in line) or "clear" in line or "#00000000" in line or '""' in line:
                        continue
                    window = "\n".join(lines[max(0, index - 4):min(len(lines), index + 4)])
                    if "cornerRadius(" not in window and "mask(" not in window and "fillWidth()" not in window and path.name not in allowed_rectangular:
                        violations.append(f"{path.relative_to(root)}:{index}: {line.strip()}")
        self.assertEqual(violations, [])

    def test_typed_default_variant_is_validated_against_allowed_values(self):
        contracts = runpy.run_path(str(root / "tools/skins/contracts.py"))
        data = {
            "contracts": {
                "Button": {
                    "parameters": ['variant: String = "bogus"'],
                    "allowedValues": {"variant": ["primary", "secondary"]},
                }
            }
        }
        with self.assertRaisesRegex(ValueError, "invalid default variant bogus"):
            contracts["registry"](data)

    def test_non_variant_defaults_validated_against_allowed_values(self):
        contracts = runpy.run_path(str(root / "tools/skins/contracts.py"))
        bad = {
            "contracts": {
                "Label": {
                    "parameters": ['tone: String = "bogus"'],
                    "allowedValues": {"tone": ["primary", "muted"]},
                }
            }
        }
        with self.assertRaisesRegex(ValueError, "invalid default tone bogus"):
            contracts["registry"](bad)
        optional = {
            "contracts": {
                "Label": {
                    "parameters": ['tone: String = ""', "weight = nil"],
                    "allowedValues": {"tone": ["primary"], "weight": ["regular"]},
                }
            }
        }
        self.assertIn("Label", contracts["registry"](optional))
        blank_variant = {
            "contracts": {
                "Button": {
                    "parameters": ['variant: String = ""'],
                    "allowedValues": {"variant": ["primary"]},
                }
            }
        }
        with self.assertRaisesRegex(ValueError, "invalid default variant "):
            contracts["registry"](blank_variant)
        del blank_variant["contracts"]["Button"]["allowedValues"]
        with self.assertRaisesRegex(ValueError, "invalid default variant "):
            contracts["registry"](blank_variant)

    def test_invalid_base_contract_is_rejected_in_any_order(self):
        contracts = runpy.run_path(str(root / "tools/skins/contracts.py"))
        for bad in (None, 42, []):
            for order in (
                {"Child": {"base": "Base"}, "Base": bad},
                {"Base": bad, "Child": {"base": "Base"}},
                {"Child": {"base": "Base"}, "Base": {"base": "Root"}, "Root": bad},
            ):
                with self.subTest(bad=bad, first=next(iter(order))):
                    with self.assertRaisesRegex(ValueError, "Invalid contract "):
                        contracts["registry"]({"contracts": order})

    def test_quoted_default_preserves_literal_leading_dot(self):
        contracts = runpy.run_path(str(root / "tools/skins/contracts.py"))
        for value, allowed in (
            ('"primary"', True),
            ('.primary', True),
            ('".primary"', False),
            ('"..primary"', False),
        ):
            with self.subTest(value=value):
                data = {
                    "contracts": {
                        "Button": {
                            "parameters": [f"variant: String = {value}"],
                            "allowedValues": {"variant": ["primary"]},
                        }
                    }
                }
                if allowed:
                    self.assertIn("Button", contracts["registry"](data))
                else:
                    with self.assertRaisesRegex(ValueError, "invalid default variant"):
                        contracts["registry"](data)
        explicit_dot = {
            "contracts": {
                "Button": {
                    "parameters": ['variant: String = ".primary"'],
                    "allowedValues": {"variant": [".primary"]},
                }
            }
        }
        self.assertIn("Button", contracts["registry"](explicit_dot))

    def test_quoted_nil_is_not_treated_as_missing_default(self):
        contracts = runpy.run_path(str(root / "tools/skins/contracts.py"))
        data = {
            "contracts": {
                "Label": {
                    "parameters": ['tone: String = "nil"'],
                    "allowedValues": {"tone": ["primary"]},
                }
            }
        }
        with self.assertRaisesRegex(ValueError, "Label: invalid default tone nil"):
            contracts["registry"](data)

    def test_protected_rejects_integer_boolean_equivalents(self):
        contracts = runpy.run_path(str(root / "tools/skins/contracts.py"))
        data = {
            "contracts": {
                "Base": {"protected": True},
                "Child": {"base": "Base", "protected": 1},
            }
        }
        with self.assertRaisesRegex(ValueError, "protected must be a boolean"):
            contracts["registry"](data)

    def test_invalid_base_allowed_values_is_rejected_in_any_order(self):
        contracts = runpy.run_path(str(root / "tools/skins/contracts.py"))
        base = {"allowedValues": None}
        child = {"base": "Base", "variant": "primary"}
        for order in (
            {"Child": child, "Base": base},
            {"Base": base, "Child": child},
        ):
            with self.subTest(first=next(iter(order))):
                with self.assertRaisesRegex(ValueError, "Base: expected an allowedValues object"):
                    contracts["registry"]({"contracts": order})


if __name__ == "__main__":
    unittest.main()
