import importlib.util
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as XML

from test_signing import SigningFixture


class DeployFeedTests(SigningFixture):
    def test_deploy_generated_feed_and_archives_verify_with_test_key(self):
        path = Path(__file__).with_name("deploy_feed.py")
        self.assertTrue(path.exists())
        spec = importlib.util.spec_from_file_location("deploy_feed", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        target = self.directory / "Target.app"
        (target / "Contents/Frameworks/Sparkle.framework/Versions/B").mkdir(parents=True)
        (target / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleVersion="101", CFBundleShortVersionString="1.101", LSMinimumSystemVersion="10.13", SUFeedURL="https://update-lab.invalid/beta/versions.xml", SUPublicEDKey=self.public)))
        archive = self.directory / "update.zip"
        archive.write_bytes(b"archive from deploy compatibility test")
        dsa = self.directory / "dsa.pem"
        subprocess.run(["openssl", "dsaparam", "-out", str(self.directory / "parameters"), "1024"], check=True, capture_output=True)
        subprocess.run(["openssl", "gendsa", "-out", str(dsa), str(self.directory / "parameters")], check=True, capture_output=True)
        module.generate(self.directory / "deploy-build", self.feed, archive, target, self.key, dsa)
        feed = self.feed.read_bytes()
        self.assertIn(b"<!-- sparkle-signatures:\n", feed)
        attrs = XML.fromstring(feed).find("channel/item/enclosure").attrib
        self.assertEqual(attrs["url"], "https://update-lab.invalid/beta/update.zip")
        self.assertIn("{http://www.andymatuschak.org/xml-namespaces/sparkle}dsaSignature", attrs)
        self.assertIn("{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature", attrs)
        self.run_tool("verify", archive, attrs["{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature"], self.public)
        content, signature = self.signed_parts()
        unsigned = self.directory / "content.xml"
        unsigned.write_bytes(content)
        result = self.run_tool("verify", unsigned, signature, self.public)
        self.assertEqual(result.returncode, 0, result.stderr)
