import io
import os
import unittest
from unittest.mock import patch

import manifest


class ManifestTests(unittest.TestCase):
    def test_check_compares_declared_sizes_with_resource_bytes(self):
        catalog = manifest.load(manifest.MANIFEST)
        self.assertEqual(manifest.problems(catalog), [])

        expected = []
        for extension in ('tgs',):
            entry = next(item for item in catalog['entries'] if item.get('ext', 'tgs') == extension)
            actual = entry['size']
            entry['size'] += 1
            expected.append('%s.%s: manifest size %d, file size %d; rerun manifest.py generate' %
                            (entry['name'], extension, actual + 1, actual))
        self.assertCountEqual(manifest.problems(catalog), expected)

    def test_prelogin_loom_animation_blocks_remote_generation(self):
        auth_dir = os.path.join(manifest.ROOT, 'packages/AuthUI/Sources/AuthUI/Loom')
        for content, expected in (
            ('AuthHeader(animation: "lottie:gift")\n', True),
            ('AuthHeader(animation: "lottie:gift:once")\n', True),
            ('AuthHeader(animation: "lottie:gift_box:once")\n', False),
        ):
            with self.subTest(content=content):
                walk = [(auth_dir, [], ['auth.email.loom'])]
                with patch.object(manifest.os, 'walk', return_value=walk), \
                        patch('builtins.open', side_effect=lambda *a, **kw: io.StringIO(content)):
                    self.assertEqual(manifest.used_before_login('gift'), expected)

        walk = [(auth_dir, [], ['auth.email.loom'])]
        with patch.object(manifest, 'load', return_value={'version': 1, 'channelId': 1, 'username': 'macostgs', 'entries': []}), \
                patch.object(manifest, 'bundled_files', return_value={'gift': '/repo/Resources/tgs/gift.tgs'}), \
                patch.object(manifest, 'remote_files', return_value={}), \
                patch.object(manifest, 'is_remote', return_value=True), \
                patch.object(manifest.os, 'walk', return_value=walk), \
                patch('builtins.open', side_effect=lambda path, mode='r', **kw: io.BytesIO(b'data') if 'b' in mode else io.StringIO('AuthHeader(animation: "lottie:gift:once")\n')):
            with self.assertRaisesRegex(SystemExit, 'gift is shown before login'):
                manifest.generate(None)

    def test_generate_rejects_invalid_sizes_before_overwrite(self):
        base = {'version': 1, 'channelId': 1, 'username': 'macostgs', 'entries': []}
        for size in (0, 2 * 1024 * 1024 + 1):
            with self.subTest(size=size):
                opened_for_write = []

                def fake_open(path, mode='r', **kw):
                    if 'w' in mode:
                        opened_for_write.append(path)
                    return io.BytesIO(b'x' * size)

                with patch.object(manifest, 'load', return_value=base), \
                        patch.object(manifest, 'bundled_files', return_value={'x': '/repo/Resources/tgs/x.tgs'}), \
                        patch.object(manifest, 'remote_files', return_value={}), \
                        patch.object(manifest, 'is_remote', return_value=False), \
                        patch.object(manifest.os, 'makedirs') as makedirs, \
                        patch('builtins.open', side_effect=fake_open):
                    with self.assertRaisesRegex(SystemExit, 'x has an invalid size'):
                        manifest.generate(None)
                self.assertEqual(opened_for_write, [])
                makedirs.assert_not_called()


if __name__ == '__main__':
    unittest.main()
