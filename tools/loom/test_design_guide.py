import contextlib
import errno
import io
import os
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock


mod = runpy.run_path(str(Path(__file__).with_name('design-guide.py')))
document_usage = mod['document_usage']
Measure = mod['Measure']
prelude_components = mod['prelude_components']
short_params = mod['short_params']


class DocumentUsageTests(unittest.TestCase):
    def test_counts_only_prelude_components_once_per_document(self):
        screens = [
            'Card { Row() Row() Extra() } CardRow() .Menu() LongMenu() _Menu() TextRow()',
            'component Card() { Row() }\nCard()\nMenu\n{ CardRow() }',
        ]
        self.assertEqual(document_usage(screens, ['Card', 'CardRow', 'Menu', 'Row']),
                         {'Row': 2, 'Card': 1, 'CardRow': 2, 'Menu': 1})

    def test_string_literals_do_not_contribute_calls_or_usage(self):
        text = r'Text("Row().padding(99) say \"Card().padding(77)\"").padding(4).color("accent")'
        measure = Measure()
        measure.scan(text)
        self.assertEqual(dict(measure.c['padding']), {4: 1})
        self.assertEqual(dict(measure.c['color.text']), {'accent': 1})
        self.assertEqual(document_usage([text], ['Row', 'Card']), {})

    def test_short_params_preserves_literal_defaults(self):
        cases = [
            ('url="a=b"', 'url = "a=b"'),
            ('title = "a  b"', 'title = "a  b"'),
            ('query = "x=1&y=2"', 'query = "x=1&y=2"'),
            (r'title = "say \"hi\", now", count = 2', r'title = "say \"hi\", now", count = 2'),
        ]
        for raw, expected in cases:
            with self.subTest(raw=raw):
                self.assertEqual(short_params(raw), expected)
                prelude = f'component Link({raw}) {{\n    Text("ok")\n}}\n'
                parsed = prelude_components(prelude)['Link']['params']
                self.assertEqual(short_params(parsed), expected)


class UnreadableFileTests(unittest.TestCase):
    prelude = 'packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom'
    screen = 'packages/Chat/Sources/Chat/Loom/chat.loom'
    guide = 'packages/LoomTelegram/Sources/LoomTelegram/Resources/design.md'
    template = 'tools/loom/design-guide.template.md'
    guidelines = 'docs/loom/design/guidelines.md'
    snippets = 'docs/loom/design/snippets.md'

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.write(self.prelude, b'component Row() {\n    Text("row")\n}\n')
        self.write(self.screen, b'Row()\n')
        self.write(self.template, b'{{guidelines}}\n')
        self.write(self.guidelines, b'Rules\n')
        self.write(self.snippets, b'Snippets\n')

    def write(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    def run_tool(self, *arguments):
        stdout, stderr = io.StringIO(), io.StringIO()
        with mock.patch.dict(mod['main'].__globals__, {'ROOT': str(self.root)}), \
                mock.patch.object(sys, 'argv', ['design-guide.py', *arguments]), \
                contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            try:
                mod['main']()
                code = 0
            except SystemExit as stop:
                code = stop.code
        return code, stdout.getvalue(), stderr.getvalue()

    def test_readable_files_still_pass(self):
        self.assertEqual(self.run_tool(), (0, 'wrote %s (6 bytes)\n' % self.guide, ''))
        self.assertEqual(self.run_tool('--check'), (0, '', ''))

    def test_a_file_that_is_not_utf8_is_named(self):
        for name in (self.screen, self.prelude, self.template, self.guidelines, self.snippets):
            for arguments in ((), ('--check',), ('--stdout',)):
                with self.subTest(name=name, arguments=arguments):
                    original = (self.root / name).read_bytes()
                    self.write(name, b'\xff\xfe\xff')
                    self.assertEqual(self.run_tool(*arguments), ('design-guide: %s is not UTF-8' % name, '', ''))
                    self.assertFalse((self.root / self.guide).exists())
                    self.write(name, original)

    def test_a_missing_file_is_named(self):
        for name in (self.prelude, self.template, self.guidelines, self.snippets):
            for arguments in ((), ('--check',), ('--stdout',)):
                with self.subTest(name=name, arguments=arguments):
                    original = (self.root / name).read_bytes()
                    (self.root / name).unlink()
                    self.assertEqual(self.run_tool(*arguments), ('design-guide: %s: %s' % (name, os.strerror(errno.ENOENT)), '', ''))
                    self.assertFalse((self.root / self.guide).exists())
                    self.write(name, original)

    def test_a_committed_guide_that_is_not_utf8_is_stale(self):
        self.write(self.guide, b'\xff\xfe\xff')
        self.assertEqual(self.run_tool('--check'), (1, '', '%s is stale; run python3 -I tools/loom/design-guide.py\n' % self.guide))
        self.assertEqual((self.root / self.guide).read_bytes(), b'\xff\xfe\xff')


if __name__ == '__main__':
    unittest.main()
