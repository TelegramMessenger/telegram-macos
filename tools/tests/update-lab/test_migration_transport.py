import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest

import build
import migration


class MigrationTransportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix="migration-transport-tests-")
        cls.addClassCleanup(cls.temporary.cleanup)
        root = Path(cls.temporary.name)
        explicit = os.environ.get("SPARKLE2_FRAMEWORK")
        framework = build.framework_path(explicit, version="2.10.1") if explicit else build.build_sparkle2(root / "framework")
        source = (build.HERE / "Sparkle2Main.swift").read_text().split('if CommandLine.arguments.last == "--runtime"')[0]
        main = root / "main.swift"
        main.write_text(source + '''
let arguments = CommandLine.arguments
if arguments.last == "--temporary-root" {
    print(NSTemporaryDirectory())
    exit(0)
}
let properties = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: arguments[1]))) as! [String: Any]
var reason: NSString?
guard let item = SUAppcastItem(dictionary: properties, failureReason: &reason) else {
    print(reason ?? "parse failed")
    exit(2)
}
if arguments.last == "parse" {
    print(item.fileURL!.absoluteString)
    exit(0)
}
let root = URL(fileURLWithPath: arguments[2])
let host = Bundle(url: root.appendingPathComponent("Host.app"))!
private let driver = MigrationDriver(host: host, feed: root.appendingPathComponent("feed.xml"), output: root.appendingPathComponent("report.txt"))
let updater = SPUUpdater(hostBundle: host, applicationBundle: host, userDriver: driver, delegate: driver)
let delegate: SPUUpdaterDelegate = driver
let request = NSMutableURLRequest(url: item.fileURL!)
delegate.updater?(updater, willDownloadUpdate: item, with: request)
print(request.url!.absoluteString)
''')
        cls.executable = root / "transport-tests"
        compiled = subprocess.run(["xcrun", "swiftc", "-O", "-module-cache-path", str(root / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(main), "-o", str(cls.executable)], capture_output=True, text=True)
        if compiled.returncode:
            raise AssertionError(compiled.stdout + compiled.stderr)
        temporary_root = Path(subprocess.check_output([str(cls.executable), "--temporary-root"], text=True).strip()) / "tg-updater"
        temporary_root.mkdir(exist_ok=True, mode=0o700)
        cls.archive_directory = tempfile.TemporaryDirectory(prefix="transport-tests-", dir=temporary_root)
        cls.addClassCleanup(cls.archive_directory.cleanup)

    def setUp(self):
        self.temporary_case = tempfile.TemporaryDirectory(dir=self.archive_directory.name)
        self.addCleanup(self.temporary_case.cleanup)
        self.root = Path(self.temporary_case.name)
        self.archive = self.root / "update.zip"
        self.archive.write_bytes(b"archive fixture")
        self.host = self.root / "Host.app/Contents"
        self.host.mkdir(parents=True)
        (self.host / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.telegram.migration-transport." + self.root.name, "CFBundleVersion": "100", "CFBundleName": "Host", "CFBundleExecutable": "Host"}))

    def invoke(self, url="https://update-lab.invalid/update.zip", archive=True, parse=False):
        properties = self.root / "item.json"
        feed = migration.feed_bytes(url, self.archive.stat().st_size, "legacy", "modern")
        enclosure = migration.XML.fromstring(feed).find("channel/item/enclosure")
        attributes = {key.replace("{http://www.andymatuschak.org/xml-namespaces/sparkle}", "sparkle:"): value for key, value in enclosure.attrib.items()}
        properties.write_text(json.dumps({"enclosure": attributes}))
        environment = {key: value for key, value in os.environ.items() if not key.startswith("TG_UPDATE_")}
        if archive:
            environment["TG_UPDATE_ARCH_LAB_ARCHIVE"] = str(self.archive)
        return subprocess.run([str(self.executable), str(properties), str(self.root), "parse" if parse else "redirect"], env=environment, capture_output=True, text=True, timeout=10)

    def test_fork_rejects_file_enclosure_before_download(self):
        result = self.invoke(url=self.archive.as_uri(), parse=True)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("http or https", result.stdout)

    def test_https_enclosure_parses_on_sparkle2(self):
        result = self.invoke(parse=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.strip(), "https://update-lab.invalid/update.zip")

    def test_download_delegate_redirects_to_private_fixture(self):
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.strip(), self.archive.as_uri())

    def test_missing_archive_is_an_explicit_failure(self):
        result = self.invoke(archive=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        report = self.root / "report.txt"
        self.assertTrue(report.exists())
        self.assertIn("invalid local migration archive", report.read_text())

    def test_archive_outside_private_root_is_rejected(self):
        outside = Path(self.temporary.name) / "outside.zip"
        outside.write_bytes(b"outside")
        self.archive = outside
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(outside.as_uri(), result.stdout)
        report = self.root / "report.txt"
        self.assertTrue(report.exists())
        self.assertIn("invalid local migration archive", report.read_text())

    def test_symlink_escape_is_rejected(self):
        outside = Path(self.temporary.name) / "escape.zip"
        outside.write_bytes(b"outside")
        self.archive.unlink()
        self.archive.symlink_to(outside)
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(self.archive.as_uri(), result.stdout)
        report = self.root / "report.txt"
        self.assertTrue(report.exists())
        self.assertIn("invalid local migration archive", report.read_text())

    def test_unexpected_enclosure_is_not_redirected(self):
        result = self.invoke(url="https://example.invalid/other.zip")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "https://example.invalid/other.zip")
        report = self.root / "report.txt"
        self.assertTrue(report.exists())
        self.assertIn("unexpected migration archive URL", report.read_text())


if __name__ == "__main__":
    unittest.main()
