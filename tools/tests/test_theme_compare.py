import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("theme_compare", Path(__file__).with_name("theme-compare.py"))
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)


class ThemeCompareTests(unittest.TestCase):
    def dump(self, color="1.000000 0.000000 0.000000 1.000000", pixels=bytes(range(16)), size=(2, 2), palette="dark", icons=True, end=True):
        records = [{"kind": "theme dump", "version": 1, "icons": icons}, {"kind": "color", "palette": palette, "name": "text", "value": color}]
        data = b"".join(json.dumps(record).encode() + b"\n" for record in records)
        if icons:
            for bubbled in (False, True):
                record = {"kind": "icon", "palette": palette, "name": "chatSearch", "scale": 1, "bubbled": bubbled, "width": size[0], "height": size[1], "pixels": 0}
                data += json.dumps(record if bubbled else {**record, "bytes": len(pixels)}).encode() + b"\n" + (b"" if bubbled else pixels)
        if end:
            data += json.dumps({"kind": "end", "colors": 1, "icons": 2 if icons else 0, "spare": []}).encode() + b"\n"
        with tempfile.NamedTemporaryFile(delete=False) as file:
            file.write(data)
        self.addCleanup(Path(file.name).unlink)
        return tool.Dump(file.name)

    def test_equal_dumps_have_no_differences(self):
        lines, failures = tool.compare(self.dump(), self.dump())
        self.assertEqual(failures, [])
        self.assertEqual(lines, ["colors: 1 of 1 the same", "icons: 2 of 2 the same, largest difference of a channel 0 of 255"])

    def test_a_changed_pixel_is_named_with_its_size(self):
        changed = bytearray(range(16))
        changed[5] += 3
        lines, failures = tool.compare(self.dump(), self.dump(pixels=bytes(changed)))
        self.assertEqual(failures, ["icon chatSearch, dark, 1x, list: 1 of 4 pixels differ, by up to 3", "icon chatSearch, dark, 1x, bubbles: 1 of 4 pixels differ, by up to 3"])
        self.assertIn("0 of 2 the same, largest difference of a channel 3 of 255", lines[1])
        lines, failures = tool.compare(self.dump(), self.dump(pixels=bytes(changed)), tolerance=3)
        self.assertEqual((failures, lines[1]), ([], "icons: 0 of 2 the same, 2 within 3, largest difference of a channel 3 of 255"))

    def test_colors_sizes_and_missing_records_count(self):
        self.assertEqual(len(tool.compare(self.dump(), self.dump(color="1.000000 0.000000 0.000001 1.000000"))[1]), 1)
        self.assertEqual(tool.compare(self.dump(), self.dump(size=(4, 1)))[1][0], "icon chatSearch, dark, 1x, list: 2 x 2 became 4 x 1")
        self.assertEqual(len(tool.compare(self.dump(), self.dump(palette="day"))[1]), 6)
        self.assertEqual(tool.compare(self.dump(palette="system"), self.dump(palette="system", color="0 0 0 0"), live=False)[1], [])

    def test_a_dump_without_icons_compares_the_colors(self):
        lines, failures = tool.compare(self.dump(), self.dump(icons=False))
        self.assertEqual((lines, failures), (["colors: 1 of 1 the same", "icons: not compared, one dump has none"], []))

    def test_an_incomplete_dump_is_refused(self):
        for options in ({"end": False}, {"pixels": bytes(12)}):
            with self.assertRaises(SystemExit):
                self.dump(**options)

    def _dump_rows(self, *rows):
        head = {"kind": "theme dump", "version": 1, "icons": True}
        data = b"".join(
            row if isinstance(row, bytes) else json.dumps(row).encode() + b"\n"
            for row in (head, *rows)
        )
        with tempfile.NamedTemporaryFile(delete=False) as file:
            file.write(data)
        self.addCleanup(Path(file.name).unlink)
        return tool.Dump(file.name)

    def test_dump_rejects_records_after_end(self):
        end = {"kind": "end", "colors": 0, "icons": 0, "spare": []}
        color = {"kind": "color", "palette": "day", "name": "x", "value": "0 0 0 1"}
        with self.assertRaises(SystemExit):
            self._dump_rows(end, color)

    def test_dump_rejects_missing_pixel_reference(self):
        icon = {"kind": "icon", "palette": "day", "name": "x", "scale": 1, "bubbled": False, "width": 1, "height": 1, "pixels": 0}
        end = {"kind": "end", "colors": 0, "icons": 1, "spare": []}
        with self.assertRaises(SystemExit):
            self._dump_rows(icon, end)

    def test_dump_rejects_reused_pixels_with_wrong_byte_count(self):
        icon = {"kind": "icon", "palette": "day", "name": "x", "scale": 1, "bubbled": False, "width": 1, "height": 1, "pixels": 0}
        end = {"kind": "end", "colors": 0, "icons": 2, "spare": []}
        with self.assertRaises(SystemExit):
            self._dump_rows({**icon, "bytes": 4}, bytes(4), {**icon, "bubbled": True, "width": 2}, end)


if __name__ == "__main__":
    unittest.main()
