import runpy
import unittest
from pathlib import Path


document_usage = runpy.run_path(str(Path(__file__).with_name('design-guide.py')))['document_usage']


class DocumentUsageTests(unittest.TestCase):
    def test_counts_only_prelude_components_once_per_document(self):
        screens = [
            'Card { Row() Row() Extra() } CardRow() .Menu() LongMenu() _Menu() TextRow()',
            'component Card() { Row() }\nCard()\nMenu\n{ CardRow() }',
        ]
        self.assertEqual(document_usage(screens, ['Card', 'CardRow', 'Menu', 'Row']),
                         {'Row': 2, 'Card': 1, 'CardRow': 2, 'Menu': 1})


if __name__ == '__main__':
    unittest.main()
