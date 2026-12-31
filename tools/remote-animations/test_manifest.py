import io
import ntpath
import os
import unittest
from unittest.mock import mock_open, patch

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
            ('AuthHeader(animation: "frames:app.gift:once")\n', True),
            ('AuthHeader(animation: "frames:app.gift_box:once")\n', False),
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

    def test_is_remote_accepts_windows_resource_paths(self):
        with patch.object(manifest, 'ROOT', r'C:\repo'), \
                patch.object(manifest.os, 'path', ntpath):
            self.assertTrue(manifest.is_remote('gift', r'C:\repo\Resources\tgs\gift.tgs'))

    def test_prelogin_swift_reference_allows_whitespace_before_delimiter(self):
        files = [('AuthUI', [], ['A.swift'])]
        for src in ('show(.gift)', 'show(.gift\n)'):
            with self.subTest(src=src):
                with patch.object(manifest.os, 'walk', return_value=files), \
                        patch('builtins.open', mock_open(read_data=src)):
                    self.assertTrue(manifest.used_before_login('gift'))

    def test_prelogin_swift_ignores_commented_animation_references(self):
        files = [('AuthUI', [], ['A.swift'])]
        with patch.object(manifest.os, 'walk', return_value=files), \
                patch('builtins.open', mock_open(read_data='// show(.gift)\n/* show(.gift) */')):
            self.assertFalse(manifest.used_before_login('gift'))

    def test_prelogin_swift_strings_never_hide_a_reference(self):
        files = [('AuthUI', [], ['A.swift'])]
        for src in ('let u = "https://x"; show(.gift)', 'let a = """\n 5" // x\n"""\nlet u = "https://x"; show(.gift)',
                    'let a = #"\\"#; let u = "https://x"; show(.gift)', 'let a = "\\(f("http://x"))"; show(.gift)', 'show("gift")'):
            with self.subTest(src=src):
                with patch.object(manifest.os, 'walk', return_value=files), \
                        patch('builtins.open', mock_open(read_data=src)):
                    self.assertTrue(manifest.used_before_login('gift'))

    def test_check_rejects_remote_animation_newly_used_before_login(self):
        catalog = manifest.load(manifest.MANIFEST)
        gift = next(entry for entry in catalog['entries'] if entry['name'] == 'gift')
        catalog['entries'] = [gift]
        path = os.path.join(manifest.ROOT, 'Resources/tgs/gift.tgs')
        with open(path, 'rb') as handle:
            data = handle.read()
        with patch.object(manifest, 'bundled_files', return_value={'gift': path}), \
                patch.object(manifest, 'remote_files', return_value={}), \
                patch.object(manifest, 'used_before_login', return_value=True), \
                patch('builtins.open', mock_open(read_data=data)):
            failures = manifest.problems(catalog)
        self.assertIn('gift is shown before login and cannot load remotely', failures)

    def test_a_manifest_that_cannot_be_read_is_reported_in_one_line(self):
        import contextlib
        import tempfile
        cases = (
            (b'[1,2', 'is not valid JSON'),
            (b'\xff\xfe', 'is not UTF-8'),
        )
        for data, reason in cases:
            for command in (manifest.check, manifest.generate):
                with self.subTest(data=data, command=command.__name__), tempfile.TemporaryDirectory() as root:
                    path = os.path.join(root, 'remote_animations.json')
                    with open(path, 'wb') as handle:
                        handle.write(data)
                    errors = io.StringIO()
                    with patch.object(manifest, 'ROOT', root), patch.object(manifest, 'MANIFEST', path), \
                            contextlib.redirect_stderr(errors), self.assertRaises(SystemExit) as stop:
                        command(None)
                    self.assertEqual(stop.exception.code, 2)
                    self.assertEqual(errors.getvalue(), 'manifest.py: remote_animations.json %s\n' % reason)

    def test_generate_refuses_a_manifest_of_the_wrong_shape(self):
        import contextlib
        import tempfile
        for data in ('[]', '{"entries": 5}', '{"version": 1, "channelId": 0, "username": "x", "entries": [1]}'):
            with self.subTest(data=data), tempfile.TemporaryDirectory() as root:
                path = os.path.join(root, 'remote_animations.json')
                with open(path, 'w') as handle:
                    handle.write(data)
                errors = io.StringIO()
                with patch.object(manifest, 'ROOT', root), patch.object(manifest, 'MANIFEST', path), \
                        contextlib.redirect_stderr(errors), self.assertRaises(SystemExit) as stop:
                    manifest.generate(None)
                self.assertEqual(stop.exception.code, 2)
                self.assertRegex(errors.getvalue(), r'^manifest\.py: remote_animations\.json: .+\n$')
                with open(path) as handle:
                    self.assertEqual(handle.read(), data)


if __name__ == '__main__':
    unittest.main()
