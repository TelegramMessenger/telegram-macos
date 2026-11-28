from pathlib import Path
import subprocess

from build import declaration, framework_path, ROOT, UPDATER
from test_signing import SigningFixture, PREFIX


class RuntimeFeedTests(SigningFixture):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        folder = Path(cls.build.name)
        source = (ROOT / UPDATER).read_text()
        extracted = folder / "Feed.swift"
        extracted.write_text("import Cocoa\nimport CryptoKit\nimport Sparkle\n" + declaration(source, r"^enum SignedUpdateFeed \{") + "\n" + declaration(source, r"^func plainUpdateText\("))
        main = folder / "main.swift"
        main.write_text('''import Foundation
let arguments = CommandLine.arguments
if arguments[1] == "text" {
    print(plainUpdateText(arguments[2]))
} else {
    let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
    guard let content = SignedUpdateFeed.content(data, publicKey: arguments[2], useLegacyVerifier: arguments.last == "legacy") else { exit(2) }
    FileHandle.standardOutput.write(content)
}
''')
        framework = framework_path()
        cls.verifier = folder / "verify-feed"
        subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(folder / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(extracted), str(main), "-o", str(cls.verifier)], check=True, capture_output=True)

    def verify(self, accepted, legacy=False, public=None):
        result = subprocess.run([str(self.verifier), str(self.feed), public or self.public, "legacy" if legacy else "normal"], capture_output=True)
        self.assertEqual(result.returncode, 0 if accepted else 2, result.stderr.decode())
        if accepted:
            self.assertEqual(result.stdout, self.original + b"\n")

    def signed(self):
        self.run_tool("sign-feed", self.feed, self.key)

    def test_signed_content_is_returned_exactly(self):
        self.signed()
        self.verify(True)

    def test_macos1013_verifier_accepts_test_key(self):
        self.signed()
        self.verify(True, legacy=True)

    def test_unsigned_feed_rejected(self):
        self.verify(False)

    def test_tampered_release_notes_rejected(self):
        self.signed()
        self.feed.write_bytes(self.feed.read_bytes().replace(b"Test", b"Evil"))
        self.verify(False)
        self.verify(False, legacy=True)

    def test_wrong_key_rejected(self):
        self.signed()
        public = self.run_tool("generate", self.directory / "wrong-key").stdout.strip()
        self.verify(False, public=public)
        self.verify(False, legacy=True, public=public)

    def test_signature_tampering_rejected(self):
        self.signed()
        content, signature = self.signed_parts()
        self.feed.write_bytes(self.feed.read_bytes().replace(signature.encode(), b"A" * 86 + b"=="))
        self.verify(False)
        self.verify(False, legacy=True)

    def test_signed_suffix_does_not_authorize_an_unsigned_prefix(self):
        self.signed()
        self.feed.write_bytes(b"<evil/>" + self.feed.read_bytes())
        self.verify(False)

    def test_content_after_signature_rejected(self):
        self.signed()
        self.feed.write_bytes(self.feed.read_bytes() + b"<evil/>")
        self.verify(False)

    def test_length_mismatch_rejected(self):
        self.signed()
        self.feed.write_bytes(self.feed.read_bytes().replace(b"length: ", b"length: 1"))
        self.verify(False)

    def test_malformed_signature_rejected_without_objc_exception(self):
        self.signed()
        content, signature = self.signed_parts()
        for invalid in [b"AA==", b"?" * 88, b""]:
            self.feed.write_bytes(content + PREFIX + b"edSignature: " + invalid + b"\nlength: " + str(len(content)).encode() + b"\n-->\n")
            self.verify(False, legacy=True)

    def test_malformed_public_key_rejected_without_objc_exception(self):
        self.signed()
        for invalid in ["AA==", "?" * 44]:
            self.verify(False, legacy=True, public=invalid)

    def test_release_notes_render_without_html_importer(self):
        result = subprocess.run([str(self.verifier), "text", '<p>New &amp; improved</p><img src="https://example.invalid/tracking"><br>Next'], check=True, capture_output=True, text=True)
        self.assertEqual(result.stdout, "New & improved\n\nNext\n")

    def test_updater_has_no_html_importer(self):
        self.assertNotIn("NSAttributedString.DocumentType.html", (ROOT / UPDATER).read_text())

    def test_signed_marker_inside_description_is_preserved(self):
        self.original = b"<rss><channel><description><![CDATA[" + PREFIX + b"text]]></description></channel></rss>"
        self.feed.write_bytes(self.original)
        self.signed()
        self.verify(True)
