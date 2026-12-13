import plistlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
CONFIG = Path('Telegram-Mac/common.xcconfig')
PLISTS = [Path(directory) / 'Info.plist' for directory in ('Telegram-Mac', 'FocusIntents', 'TelegramShare')]


class BundleVersionTests(unittest.TestCase):
    def test_all_targets_and_release_channels_inherit_versions(self):
        for plist in PLISTS:
            with self.subTest(plist=plist), (ROOT / plist).open('rb') as stream:
                info = plistlib.load(stream)
                self.assertEqual(info['CFBundleVersion'], '$(CURRENT_PROJECT_VERSION)')
                self.assertEqual(info['CFBundleShortVersionString'], '$(MARKETING_VERSION)')

        configurations = list((ROOT / 'Telegram-Mac').glob('*.xcconfig')) + list((ROOT / 'configurations').glob('*.xcconfig'))
        for configuration in configurations:
            if configuration == ROOT / CONFIG:
                continue
            with self.subTest(configuration=configuration):
                contents = configuration.read_text()
                self.assertRegex(contents, r'(?m)^\s*#include\s+"common\.xcconfig"\s*$')
                self.assertNotRegex(contents, r'(?m)^\s*(MARKETING_VERSION|CURRENT_PROJECT_VERSION)\s*=')

    def test_release_bump_updates_the_shared_source_and_rejects_stale_products(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for path in [CONFIG, *PLISTS, Path('tools/bundle_version.py'), Path('tools/bump_build_number.sh')]:
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / path, root / path)

            helper = [sys.executable, str(root / 'tools/bundle_version.py')]
            config = str(root / CONFIG)
            version = subprocess.check_output([*helper, 'get', config, 'MARKETING_VERSION'], text=True).strip()
            next_version = f'{int(version.split(".")[0]) + 1}.0'
            common = root / CONFIG
            updated, replacements = re.subn(
                r'(?m)^([ \t]*MARKETING_VERSION[ \t]*=[ \t]*)[0-9.]+',
                lambda match: match[1] + next_version, common.read_text(),
            )
            self.assertEqual(replacements, 1)
            common.write_text(updated)
            build = int(subprocess.check_output([*helper, 'get', config, 'CURRENT_PROJECT_VERSION'], text=True))
            for bump_args in [[], ['Telegram-Mac/Info.plist']]:
                subprocess.run(['sh', 'tools/bump_build_number.sh', *bump_args], cwd=root, check=True)
                build += 1
                actual = subprocess.check_output([*helper, 'get', config, 'CURRENT_PROJECT_VERSION'], text=True)
                self.assertEqual(int(actual), build)
            for path in PLISTS:
                self.assertEqual((root / path).read_bytes(), (ROOT / path).read_bytes())

            products = [root / 'app.plist', root / 'extension.plist']
            expected = {'CFBundleVersion': str(build), 'CFBundleShortVersionString': next_version}
            for path in products:
                path.write_bytes(plistlib.dumps(expected, fmt=plistlib.FMT_BINARY))
            verify = [*helper, 'verify', config, *products]
            subprocess.run(verify, check=True)
            for key, stale in [('CFBundleVersion', str(build - 1)), ('CFBundleShortVersionString', version)]:
                with self.subTest(stale_key=key):
                    products[1].write_bytes(plistlib.dumps({**expected, key: stale}, fmt=plistlib.FMT_BINARY))
                    result = subprocess.run(verify, capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(key, result.stderr)


if __name__ == '__main__':
    unittest.main()
