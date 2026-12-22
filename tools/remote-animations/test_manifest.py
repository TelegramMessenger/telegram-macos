import unittest

import manifest


class ManifestTests(unittest.TestCase):
    def test_check_compares_declared_sizes_with_resource_bytes(self):
        catalog = manifest.load(manifest.MANIFEST)
        self.assertEqual(manifest.problems(catalog), [])

        expected = []
        for extension in ('tgs', 'scn'):
            entry = next(item for item in catalog['entries'] if item.get('ext', 'tgs') == extension)
            actual = entry['size']
            entry['size'] += 1
            expected.append('%s.%s: manifest size %d, file size %d; rerun manifest.py generate' %
                            (entry['name'], extension, actual + 1, actual))
        self.assertCountEqual(manifest.problems(catalog), expected)


if __name__ == '__main__':
    unittest.main()
