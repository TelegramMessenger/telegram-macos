import os
from pathlib import Path
import plistlib
import subprocess

from build import extract, declaration, channel_fixture, framework_path, ROOT, UPDATER
from test_signing import SigningFixture


class FeedIngressTests(SigningFixture):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        folder = Path(cls.build.name)
        framework = framework_path()
        source = extract((ROOT / UPDATER).read_text()) + "\n" + channel_fixture((ROOT / UPDATER).read_text())
        main = folder / "main.swift"
        main.write_text(source + "\n" + (Path(__file__).with_name("FeedIngressMain.swift")).read_text())
        cls.executable = folder / "feed-ingress"
        subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(folder / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(Path(__file__).with_name("Stubs.swift")), str(main), "-o", str(cls.executable)], check=True)

    def setUp(self):
        super().setUp()
        self.original = b'''<?xml version="1.0"?><rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><title>Test</title><description><![CDATA[<img src="https://example.invalid/tracking">]]></description><enclosure url="http://127.0.0.1:9/update.zip" sparkle:version="101" length="10" sparkle:dsaSignature="AA=="/></item></channel></rss>'''
        self.feed.write_bytes(self.original)
        self.host = self.directory / "Host.app"
        (self.host / "Contents").mkdir(parents=True)
        (self.host / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.telegram.feed-tests." + self.directory.name, "CFBundleVersion": "100", "CFBundleName": "FeedTest", "CFBundleExecutable": "FeedTest", "SUPublicEDKey": self.public, "SUFeedURL": "https://feed.test/versions.xml", "SUVerifyUpdateBeforeExtraction": True, "SURequireSignedFeed": True}))

    def check_feed(self, use_http=False, mode="http", status="200", stream=None):
        url = self.feed.as_uri()
        if use_http:
            url = "http://feed.test/feed.xml"
        report = self.directory / "report.txt"
        home = self.directory / "home"
        home.mkdir(exist_ok=True)
        environment = dict(os.environ, CFFIXED_USER_HOME=str(home), TG_UPDATE_ARCH_LAB=str(report), TG_UPDATE_ARCH_LAB_HOST=str(self.host), TG_UPDATE_ARCH_LAB_FEED=url, TG_UPDATE_ARCH_LAB_FEED_PUBLIC_KEY=self.public, FEED_FILE=str(self.feed), INGRESS_MODE=mode, HTTP_STATUS=status)
        if stream:
            environment["FEED_STREAM"] = stream
        result = subprocess.run([str(self.executable)], env=environment, capture_output=True, timeout=15)
        self.assertIn(result.returncode, (0, 2), result.stderr.decode())
        return result.stdout.decode()

    def test_stream_without_content_length_is_stopped_at_limit(self):
        report = self.check_feed(use_http=True, stream="unknown")
        self.assertIn("feed exceeds", report)
        self.assertNotIn("stream completed", report)
        self.assertNotIn("item 101", report)

    def test_oversize_content_length_is_rejected_before_body(self):
        report = self.check_feed(use_http=True, stream="declared")
        self.assertIn("feed exceeds", report)
        self.assertNotIn("stream completed", report)

    def test_false_small_content_length_cannot_bypass_limit(self):
        report = self.check_feed(use_http=True, stream="false-small")
        self.assertIn("feed exceeds", report)
        self.assertNotIn("stream completed", report)

    def test_oversize_file_is_rejected_during_read(self):
        self.feed.write_bytes(b"x" * ((8 << 20) + 1))
        self.assertIn("feed exceeds", self.check_feed())

    def test_exact_limit_reaches_authentication(self):
        self.feed.write_bytes(b"x" * (8 << 20))
        for use_http in [False, True]:
            with self.subTest(use_http=use_http):
                report = self.check_feed(use_http=use_http)
                self.assertIn("feed signature", report)
                self.assertNotIn("feed exceeds", report)

    def test_cancelled_transport_releases_its_session_and_delegate(self):
        report = self.check_feed(use_http=True, mode="transport-lifetime", stream="unknown")
        self.assertEqual(report, "released cancelled transport\n")

    def test_unsigned_local_feed_is_rejected_before_item_selection(self):
        report = self.check_feed()
        self.assertIn("feed signature", report)
        self.assertNotIn("item 101", report)
        self.assertNotIn("loading update.zip", report)

    def test_tampered_http_feed_is_rejected_before_item_selection(self):
        self.run_tool("sign-feed", self.feed, self.key)
        self.feed.write_bytes(self.feed.read_bytes().replace(b"Test", b"Evil"))
        report = self.check_feed(use_http=True)
        self.assertIn("feed signature", report)
        self.assertNotIn("item 101", report)

    def test_valid_http_feed_reaches_item_selection(self):
        self.run_tool("sign-feed", self.feed, self.key)
        report = self.check_feed(use_http=True)
        self.assertIn("item 101", report)
        self.assertNotIn("feed signature", report)

    def test_signed_malformed_xml_is_an_error(self):
        content = b"<rss><channel>\n"
        self.feed.write_bytes(content)
        signature = self.run_tool("sign", self.feed, self.key).stdout.strip()
        self.feed.write_bytes(content + f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(content)}\n-->\n".encode())
        report = self.check_feed(mode="direct")
        self.assertNotIn("item 101", report)
        self.assertTrue(report.strip())

    def test_channel_callback_accepts_a_signed_feed(self):
        self.run_tool("sign-feed", self.feed, self.key)
        self.assertIn("item 101", self.check_feed(mode="direct"))

    def test_channel_callback_rejects_an_unsigned_feed(self):
        self.assertIn("feed signature", self.check_feed(mode="direct"))

    def test_internal_driver_accepts_signed_channel_feed(self):
        self.run_tool("sign-feed", self.feed, self.key)
        report = self.check_feed(mode="channel-driver")
        self.assertIn("channel feed received", report)
        self.assertIn("item 101", report)

    def test_internal_driver_rejects_unsigned_channel_feed(self):
        report = self.check_feed(mode="channel-driver")
        self.assertIn("channel feed received", report)
        self.assertIn("feed signature", report)

    def test_old_verification_failure_cannot_abort_new_check(self):
        self.run_tool("sign-feed", self.feed, self.key)
        self.assertIn("item 101", self.check_feed(mode="stale"))

    def test_cancelled_verification_does_not_publish_items(self):
        self.run_tool("sign-feed", self.feed, self.key)
        self.assertEqual(self.check_feed(mode="cancel"), "cancelled\n")

    def test_non_success_http_response_is_rejected(self):
        self.run_tool("sign-feed", self.feed, self.key)
        report = self.check_feed(use_http=True, status="404")
        self.assertIn("Downloading the update feed failed", report)
        self.assertNotIn("item 101", report)

    def test_channel_uses_the_same_authenticated_ingress(self):
        source = declaration((ROOT / UPDATER).read_text(), r"^private final class InternalUpdateDriver:")
        self.assertIn("receiveFeed(data, generation:", source)
        self.assertNotIn("parseAppcastItems", source)

    def test_http_does_not_call_unauthenticated_sparkle_fetch(self):
        source = declaration((ROOT / UPDATER).read_text(), r"^private class ExternalUpdateDriver:")
        check = declaration(source, r"^    func checkForUpdates\(")
        self.assertNotIn("super.checkForUpdates", check)
