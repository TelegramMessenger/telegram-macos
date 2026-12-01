from pathlib import Path
import re
import unittest

root = Path(__file__).resolve().parents[3]
packages = ['PollResultsUI', 'PassportUI', 'ComposeUI', 'AuthUI', 'CommunityUI', 'PeerInfoUI', 'SettingsUI', 'ChatUI', 'ChatListUI']
files = [p for name in packages for p in (root / 'packages' / name / 'Sources').rglob('*.swift')]

class LocalImportRoutingTests(unittest.TestCase):
    def test_external_imports_do_not_use_host_decoders(self):
        unsafe = re.compile(r'\bNSImage\s*\(\s*(?:contentsOfFile|contentsOf|data|pasteboard)\s*:|\bCGImageSourceCreateWith(?:URL|Data)\s*\(')
        failures = []
        for path in files:
            source = re.sub(r'/\*.*?\*/|//[^\n]*', '', path.read_text(), flags=re.S)
            if unsafe.search(source):
                failures.append(str(path.relative_to(root)))
        self.assertEqual(failures, [])

if __name__ == '__main__':
    unittest.main()
