import json
import runpy
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, mock_open, patch

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import loom_app_data

bindings = runpy.run_path(str(TOOLS / "loom-bindings"))


class LoomAppDataTests(unittest.TestCase):
    def _generate(self, fn):
        data = json.dumps([{"name": "ws", "functions": [fn]}])
        path = Mock(**{"read_text.return_value": data})
        with patch("builtins.open", mock_open()) as handle:
            loom_app_data.generate(path, "out", bindings["swift_name"], bindings["swift_type"])
            return handle().write.call_args.args[0]

    def test_value_expr_empty_record_uses_dictionary_literal(self):
        self.assertEqual(loom_app_data.value_expr({}), ".record([:])")
        self.assertEqual(loom_app_data.value_expr({"a": 1}), '.record(["a": .int(1)])')

    def test_decode_value_array_matches_any_array(self):
        self.assertEqual(loom_app_data.decode("[value]"), loom_app_data.decode("[any]"))
        self.assertEqual(loom_app_data.decode("[value]?"), "try decoder.optional(.list)")

    def test_qualified_command_name_is_prefixed_once(self):
        out = self._generate({"name": "ws.save", "command": "workspace"})
        self.assertIn("case save", out)
        self.assertIn('static let actions = ["ws.save"]', out)
        self.assertIn('case "ws.save":', out)
        self.assertNotIn("ws.ws.save", out)

    def test_workspace_four_string_arguments_use_regular_case(self):
        out = self._generate({
            "name": "save",
            "command": "workspace",
            "parameters": ["a", "b", "c", "d"],
            "parameterTypes": ["string"] * 4,
        })
        self.assertIn("case save(String, String, String, String)", out)


if __name__ == "__main__":
    unittest.main()
