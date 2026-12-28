import runpy
import unittest
from pathlib import Path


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


if __name__ == '__main__':
    unittest.main()
