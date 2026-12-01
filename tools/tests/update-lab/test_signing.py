import base64
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
PREFIX = b"<!-- sparkle-signatures:\n"


class SigningFixture(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.TemporaryDirectory(prefix="update-signing-tests-")
        cls.tool = Path(cls.build.name) / "ed25519-sign"
        subprocess.run(["xcrun", "swiftc", "-module-cache-path", str(Path(cls.build.name) / "modules"), str(ROOT / "buildbox/ed25519-sign.swift"), "-o", str(cls.tool)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.build.cleanup()

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="update-signing-fixture-")
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.key = self.directory / "test-key"
        self.public = self.run_tool("generate", self.key).stdout.strip()
        self.feed = self.directory / "feed.xml"
        self.original = b'<?xml version="1.0"?><rss version="2.0"><channel><title>Test &amp; update</title></channel></rss>'
        self.feed.write_bytes(self.original)

    def run_tool(self, *arguments, success=True):
        result = subprocess.run([str(self.tool), *map(str, arguments)], capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def signed_parts(self):
        data = self.feed.read_bytes()
        content, trailer = data.rsplit(PREFIX, 1)
        lines = trailer.decode().splitlines()
        self.assertEqual(lines[2:], ["-->"])
        signature = lines[0].removeprefix("edSignature: ")
        self.assertEqual(len(base64.b64decode(signature)), 64)
        self.assertEqual(int(lines[1].removeprefix("length: ")), len(content))
        return content, signature


class SigningTests(SigningFixture):
    def test_sparkle_296_extracts_the_signed_feed(self):
        folder = self.directory / "fork"
        folder.mkdir()
        for name in ["SPUExtractSignedFeed.h", "SPUExtractSignedFeed.m"]:
            (folder / name).write_bytes((ROOT / "submodules/Sparkle/Sparkle" / name).read_bytes())
        main = folder / "main.m"
        main.write_text('''#import "SPUExtractSignedFeed.h"
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        NSString *signature = nil;
        uint64_t length = 0;
        NSData *content = SPUExtractAppcastContent(data, &signature, &length);
        if (signature == nil || content.length != length) return 3;
        NSData *result = [NSJSONSerialization dataWithJSONObject:@{ @"signature": signature, @"content": [content base64EncodedStringWithOptions:0] } options:0 error:nil];
        [[NSFileHandle fileHandleWithStandardOutput] writeData:result];
    }
    return 0;
}
''')
        binary = folder / "extract"
        subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Foundation", str(folder / "SPUExtractSignedFeed.m"), str(main), "-o", str(binary)], check=True, capture_output=True)
        self.run_tool("sign-feed", self.feed, self.key)
        parsed = json.loads(subprocess.run([str(binary), str(self.feed)], check=True, capture_output=True).stdout)
        content = base64.b64decode(parsed["content"])
        self.assertEqual(content, self.original + b"\n")
        unsigned = folder / "content.xml"
        unsigned.write_bytes(content)
        self.run_tool("verify", unsigned, parsed["signature"], self.public)

    def test_feed_signature_covers_exact_content(self):
        self.run_tool("sign-feed", self.feed, self.key)
        content, signature = self.signed_parts()
        self.assertEqual(content, self.original + b"\n")
        unsigned = self.directory / "unsigned.xml"
        unsigned.write_bytes(content)
        self.run_tool("verify", unsigned, signature, self.public)

    def test_resigning_replaces_trailer_without_changing_content(self):
        self.run_tool("sign-feed", self.feed, self.key)
        first = self.signed_parts()[0]
        self.run_tool("sign-feed", self.feed, self.key)
        content, signature = self.signed_parts()
        self.assertEqual(content, first)
        self.assertEqual(self.feed.read_bytes().count(PREFIX), 1)
        unsigned = self.directory / "unsigned.xml"
        unsigned.write_bytes(content)
        self.run_tool("verify", unsigned, signature, self.public)

    def test_tampered_feed_does_not_verify(self):
        self.run_tool("sign-feed", self.feed, self.key)
        content, signature = self.signed_parts()
        unsigned = self.directory / "tampered.xml"
        unsigned.write_bytes(content.replace(b"Test", b"Evil"))
        self.run_tool("verify", unsigned, signature, self.public, success=False)

    def test_wrong_key_does_not_verify(self):
        other = self.directory / "other-test-key"
        public = self.run_tool("generate", other).stdout.strip()
        signature = self.run_tool("sign", self.feed, self.key).stdout.strip()
        self.run_tool("verify", self.feed, signature, public, success=False)

    def test_every_archive_variant_and_delta_has_its_own_signature(self):
        signatures = []
        for name in ["universal.zip", "arm64.tar.xz", "arm64Bcj.tar.xz", "x86_64.tar.xz", "arm64.delta"]:
            archive = self.directory / name
            archive.write_bytes(name.encode() * 100)
            signature = self.run_tool("sign", archive, self.key).stdout.strip()
            self.run_tool("verify", archive, signature, self.public)
            signatures.append(signature)
        self.assertEqual(len(set(signatures)), 5)

    def test_missing_private_key_leaves_feed_unchanged(self):
        self.run_tool("sign-feed", self.feed, self.directory / "missing", success=False)
        self.assertEqual(self.feed.read_bytes(), self.original)

    def test_malformed_xml_is_not_signed(self):
        self.feed.write_bytes(b"<rss><channel>")
        self.run_tool("sign-feed", self.feed, self.key, success=False)
        self.assertEqual(self.feed.read_bytes(), b"<rss><channel>")

    def test_signature_marker_in_content_is_not_truncated(self):
        content = b"<rss><channel><description><![CDATA[" + PREFIX + b"text]]></description></channel></rss>\n"
        self.feed.write_bytes(content)
        self.run_tool("sign-feed", self.feed, self.key)
        self.assertEqual(self.signed_parts()[0], content)

    def test_private_key_generation_never_replaces_existing_key(self):
        before = self.key.read_bytes()
        self.run_tool("generate", self.key, success=False)
        self.assertEqual(self.key.read_bytes(), before)
        self.assertEqual(self.key.stat().st_mode & 0o777, 0o600)


class SigningPreflightTests(SigningFixture):
    def test_app_plist_contains_the_production_public_key(self):
        info = plistlib.loads((ROOT / "Telegram-Mac/Info.plist").read_bytes())
        self.assertEqual(info.get("SUPublicEDKey"), "1kFPVqhl5OcffO9FgaRP375S+5Lqr6T0mIcXla57QGA=")

    def test_app_plist_preflight_with_test_key(self):
        info = plistlib.loads((ROOT / "Telegram-Mac/Info.plist").read_bytes())
        self.assertIn("SUPublicEDKey", info)
        info["SUPublicEDKey"] = self.public
        self.info.write_bytes(plistlib.dumps(info))
        result = self.preflight()
        self.assertEqual(result.returncode, 0, result.stderr)

    def setUp(self):
        super().setUp()
        self.info = self.directory / "Telegram.app/Contents/Info.plist"
        self.info.parent.mkdir(parents=True)
        (self.info.parent / "Frameworks/Sparkle.framework/Versions/B").mkdir(parents=True)
        self.info.write_bytes(plistlib.dumps({"SUPublicEDKey": self.public}))
        self.deploy = self.directory / "deploy"
        (self.deploy / "stable-versions").mkdir(parents=True)
        (self.deploy / "stable-versions/Utils.swift").write_text('let prefix = "<!-- sparkle-signatures:\\n"\n')

    def preflight(self, tag="Beta", key=None):
        environment = dict(os.environ, SPARKLE_ED_KEY_FILE=str(key or self.key))
        return subprocess.run(["python3", str(ROOT / "buildbox/check-update-signing.py"), tag, str(self.info), str(self.deploy)], env=environment, capture_output=True, text=True)

    def test_current_beta_source_plist_does_not_require_ed_key(self):
        self.info = self.directory / "Telegram-Mac/Info.plist"
        self.info.parent.mkdir()
        self.info.write_bytes(subprocess.check_output(["git", "show", "origin/beta:Telegram-Mac/Info.plist"], cwd=ROOT))
        (self.deploy / "stable-versions/Utils.swift").write_text("")
        result = self.preflight(key=self.directory / "missing")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_legacy_embedded_layout_does_not_require_ed_key_or_modern_deploy(self):
        versions = self.info.parent / "Frameworks/Sparkle.framework/Versions"
        (versions / "B").rmdir()
        (versions / "A/Resources/Autoupdate.app/Contents/MacOS").mkdir(parents=True)
        self.info.write_bytes(plistlib.dumps({"SUPublicDSAKeyFile": "dsa_pub.pem"}))
        (self.deploy / "stable-versions/Utils.swift").write_text("")
        result = self.preflight(key=self.directory / "missing")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_key_is_a_clear_ci_failure(self):
        result = self.preflight(key=self.directory / "missing")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing Sparkle EdDSA private key", result.stderr)
        self.assertIn(str(self.directory / "missing"), result.stderr)

    def test_test_key_matching_plist_is_sufficient(self):
        result = self.preflight()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_wrong_key_fails_before_build(self):
        other = self.directory / "other-key"
        self.run_tool("generate", other)
        result = self.preflight(key=other)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not match SUPublicEDKey", result.stderr)

    def test_old_deploy_fails_before_build(self):
        (self.deploy / "stable-versions/Utils.swift").write_text("")
        result = self.preflight()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("cannot sign Sparkle feeds", result.stderr)

    def test_app_store_does_not_require_sparkle(self):
        self.info.unlink()
        result = self.preflight(tag="AppStore", key=self.directory / "missing")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_plist_key_cannot_bypass_private_key_requirement(self):
        self.info.write_bytes(plistlib.dumps({"SUPublicDSAKeyFile": "dsa_pub.pem"}))
        result = self.preflight(key=self.directory / "missing")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing Sparkle EdDSA private key", result.stderr)

    def test_missing_plist_key_with_existing_key_is_rejected(self):
        self.info.write_bytes(plistlib.dumps({"SUPublicDSAKeyFile": "dsa_pub.pem"}))
        result = self.preflight()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SUPublicEDKey", result.stderr)

    def test_malformed_public_key_is_rejected(self):
        self.info.write_bytes(plistlib.dumps({"SUPublicEDKey": "not-a-key"}))
        result = self.preflight()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("32-byte", result.stderr)

    def test_stable_has_same_key_requirement(self):
        result = self.preflight(tag="Stable", key=self.directory / "missing")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing Sparkle EdDSA private key", result.stderr)


if __name__ == "__main__":
    unittest.main()
