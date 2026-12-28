import io
import os
import plistlib
import shutil
import stat
import struct
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch
from xml.etree import ElementTree

import release

NAMESPACE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
KEY = "key"


def windows_program(machine):
    return b"MZ" + bytes(58) + struct.pack("<I", 64) + b"PE\0\0" + struct.pack("<H", machine) + bytes(64)


def linux_program(machine):
    return b"\x7fELF\x02\x01" + bytes(12) + struct.pack("<H", machine) + bytes(64)


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.folder = Path(scratch.name)
        self.key = KEY

    def package(self, name, program, *, program_root=None, extra_root=False, directory_entry=False, symlink=False, **changes):
        information = {"CFBundleShortVersionString": "13.5", "CFBundleVersion": "283875", "SUFeedURL": "https://example.org/versions.xml", "SUPublicEDKey": self.key, **changes}
        path = self.folder / name
        root = name.split(".")[0]
        files = {
            f"{root}/Telegram_Strings.resources/Info.plist": b"another",
            f"{root}/Info.plist": plistlib.dumps({key: value for key, value in information.items() if value is not None}),
            f"{program_root or root}/{'Telegram.exe' if name.endswith('.zip') else 'Telegram.bin'}": program,
        }
        if extra_root:
            files["other/readme.txt"] = b"unrelated"
        alias = f"{root}/Telegram_Strings.resources/alias"
        if name.endswith(".zip"):
            with zipfile.ZipFile(path, "w") as archive:
                if directory_entry:
                    archive.writestr(root + "/", b"")
                for file, data in files.items():
                    archive.writestr(file, data)
                if symlink:
                    link = zipfile.ZipInfo(alias)
                    link.create_system = 3
                    link.external_attr = (stat.S_IFLNK | 0o777) << 16
                    archive.writestr(link, b"Info.plist")
            return path
        with tarfile.open(path, "w:gz") as archive:
            if directory_entry:
                directory = tarfile.TarInfo(root)
                directory.type = tarfile.DIRTYPE
                archive.addfile(directory)
            for file, data in files.items():
                member = tarfile.TarInfo(file)
                member.size = len(data)
                archive.addfile(member, io.BytesIO(data))
            if symlink:
                link = tarfile.TarInfo(alias)
                link.type = tarfile.SYMTYPE
                link.linkname = "Info.plist"
                archive.addfile(link)
        return path

    def four(self):
        return [
            self.package("Telegram-windows-x86_64.zip", windows_program(0x8664)),
            self.package("Telegram-windows-arm64.zip", windows_program(0xAA64)),
            self.package("Telegram-linux-x86_64.tar.gz", linux_program(62)),
            self.package("Telegram-linux-aarch64.tar.gz", linux_program(183)),
        ]

    def run_script(self, *packages, address="https://example.org/files", notes=None, key="key"):
        output = self.folder / "versions.xml"
        arguments = ["release.py", *map(str, packages), "--key", str(key), "--address", address, "--output", str(output)]
        if notes:
            (self.folder / "notes.txt").write_text(notes, "utf-8")
            arguments += ["--notes", str(self.folder / "notes.txt")]
        with patch.object(sys, "argv", arguments), patch("builtins.print"):
            release.main()
        return output

    def stand_in(self, *arguments):
        return {"public": KEY, "sign": "signature+/=", "sign-feed": ""}[arguments[0]]

    def test_one_item_holds_every_system(self):
        packages = self.four()
        with patch.object(release, "signer", side_effect=self.stand_in) as signer:
            output = self.run_script(*packages, notes="• Faster <start> & \"quit\"\nSecond line\n")
        items = ElementTree.parse(output).findall("channel/item")
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0].findtext("description"), "• Faster &lt;start&gt; &amp; \"quit\"<br>Second line")
        enclosures = items[0].findall("enclosure")
        self.assertEqual([one.get(NAMESPACE + "os") for one in enclosures], ["windows-x64", "windows-arm64", "linux-x64", "linux-arm64"])
        self.assertEqual({one.get(NAMESPACE + "version") for one in enclosures}, {"283875"})
        self.assertEqual({one.get(NAMESPACE + "edSignature") for one in enclosures}, {"signature+/="})
        self.assertEqual([one.get("url") for one in enclosures], [f"https://example.org/files/{path.name}" for path in packages])
        self.assertEqual([one.get("length") for one in enclosures], [str(path.stat().st_size) for path in packages])
        self.assertEqual(signer.call_args.args[0], "sign-feed")

    def test_failed_feed_signing_leaves_output_alone(self):
        package = self.package("first.zip", windows_program(0x8664))
        output = self.folder / "versions.xml"

        def fail(command, *args):
            if command == "sign-feed":
                args[0].write_bytes(b"incomplete feed")
                raise SystemExit("feed signing failed")
            return self.stand_in(command, *args)

        for previous in (None, b"previous feed"):
            with self.subTest(previous=previous):
                if previous is not None:
                    output.write_bytes(previous)
                before = set(self.folder.iterdir())
                with patch.object(release, "signer", side_effect=fail), self.assertRaisesRegex(SystemExit, "feed signing failed"):
                    self.run_script(package)
                self.assertEqual(set(self.folder.iterdir()), before)
                if previous is not None:
                    self.assertEqual(output.read_bytes(), previous)

    def test_read_only_feed_is_not_replaced(self):
        package = self.package("first.zip", windows_program(0x8664))
        output = self.folder / "versions.xml"
        output.write_bytes(b"previous feed")
        output.chmod(0o444)
        self.addCleanup(output.chmod, 0o600)
        if os.access(output, os.W_OK):
            self.skipTest("the current user can still write to a read-only file")
        with patch.object(release, "signer", side_effect=self.stand_in), self.assertRaisesRegex(SystemExit, "not writable"):
            self.run_script(package)
        self.assertEqual(output.read_bytes(), b"previous feed")

    @unittest.skipIf(sys.platform == "win32", "POSIX permissions and symlinks")
    def test_publish_replaces_link_target_only_after_signing(self):
        package = self.package("first.zip", windows_program(0x8664))
        target = self.folder / "published.xml"
        target.write_bytes(b"previous feed")
        target.chmod(0o640)
        output = self.folder / "versions.xml"
        output.symlink_to(target.name)

        def finish(command, *args):
            if command == "sign-feed":
                self.assertEqual(output.read_bytes(), b"previous feed")
                self.assertIsNotNone(ElementTree.parse(args[0]).find("channel/item/enclosure"))
                args[0].write_bytes(b"finished feed")
                return ""
            return self.stand_in(command, *args)

        before = set(self.folder.iterdir())
        with patch.object(release, "signer", side_effect=finish):
            self.run_script(package)
        self.assertEqual(set(self.folder.iterdir()), before)
        self.assertTrue(output.is_symlink())
        self.assertEqual(target.read_bytes(), b"finished feed")
        self.assertEqual(target.stat().st_mode & 0o777, 0o640)

    def test_executable_format_must_match_the_platform(self):
        for name, program in (
            ("wrong.zip", linux_program(62)),
            ("wrong.tar.gz", windows_program(0x8664)),
        ):
            with self.subTest(name=name):
                package = self.package(name, program)
                with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    with self.assertRaisesRegex(SystemExit, "no program for Linux or Windows"):
                        self.run_script(package)
                    signer.assert_not_called()
                self.assertFalse((self.folder / "versions.xml").exists())

    def test_feed_output_cannot_replace_a_package(self):
        package = self.package("first.zip", windows_program(0x8664))
        original = package.read_bytes()
        outputs = [package]
        if sys.platform != "win32":
            link = self.folder / "feed-link.xml"
            link.symlink_to(package)
            outputs.append(link)
        for output in outputs:
            with self.subTest(output=output.name):
                arguments = ["release.py", str(package), "--key", "key", "--address", "https://example.org/files", "--output", str(output)]
                with patch.object(sys, "argv", arguments), patch("builtins.print"), patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    with self.assertRaisesRegex(SystemExit, "must not replace a package"):
                        release.main()
                    signer.assert_not_called()
                self.assertEqual(package.read_bytes(), original)

    def test_packages_that_do_not_belong_together_are_refused(self):
        first = self.package("first.zip", windows_program(0x8664))
        cases = [
            (self.package("later.tar.gz", linux_program(62), CFBundleVersion="283876"), "build is 283875 and 283876"),
            (self.package("other.tar.gz", linux_program(62), SUPublicEDKey="another"), "key is another and key"),
            (self.package("same.zip", windows_program(0x8664)), "more than one package for windows-x64"),
            (self.package("silent.tar.gz", linux_program(62), SUFeedURL=None), "packed without --feed"),
            (self.package("mips.tar.gz", linux_program(8)), "no program for Linux or Windows"),
        ]
        for package, message in cases:
            with self.subTest(message), patch.object(release, "signer", side_effect=self.stand_in) as signer:
                with self.assertRaisesRegex(SystemExit, message):
                    self.run_script(first, package)
                signer.assert_not_called()

    def test_packages_with_the_same_public_name_are_refused_before_signing(self):
        for name, first, second in (
            ("Telegram.zip", windows_program(0x8664), windows_program(0xAA64)),
            ("Telegram.tar.gz", linux_program(62), linux_program(183)),
        ):
            with self.subTest(name=name):
                original = self.package(name, first)
                other_dir = self.folder / "arm64"
                other_dir.mkdir(exist_ok=True)
                other = self.package("other" + name, second).rename(other_dir / name)
                output = self.folder / "versions.xml"
                output.write_bytes(b"previous feed")
                with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    with self.assertRaisesRegex(SystemExit, "more than one package named"):
                        self.run_script(original, other)
                    signer.assert_not_called()
                self.assertEqual(output.read_bytes(), b"previous feed")

    def test_explicit_app_directory_is_allowed(self):
        packages = [
            self.package("windows.zip", windows_program(0x8664), directory_entry=True),
            self.package("linux.tar.gz", linux_program(62), directory_entry=True),
        ]
        with patch.object(release, "signer", side_effect=self.stand_in) as signer:
            output = self.run_script(*packages)
        self.assertEqual(signer.call_count, 4)
        self.assertEqual(len(ElementTree.parse(output).findall("channel/item/enclosure")), 2)

    def test_symbolic_links_in_resources_are_refused_before_signing(self):
        output = self.folder / "versions.xml"
        for name, program in [("windows.zip", windows_program(0x8664)), ("linux.tar.gz", linux_program(62))]:
            with self.subTest(name=name):
                package = self.package(name, program, directory_entry=True, symlink=True)
                output.write_bytes(b"previous feed")
                with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    with self.assertRaisesRegex(SystemExit, "is not a package"):
                        self.run_script(package)
                    signer.assert_not_called()
                self.assertEqual(output.read_bytes(), b"previous feed")

    def test_packages_with_more_than_one_root_are_refused_before_signing(self):
        for name, program in [("windows.zip", windows_program(0x8664)), ("linux.tar.gz", linux_program(62))]:
            for changes in [{"program_root": "other"}, {"extra_root": True}]:
                with self.subTest(name=name, changes=changes):
                    package = self.package(name, program, **changes)
                    with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                        with self.assertRaisesRegex(SystemExit, "is not a package"):
                            self.run_script(package)
                        signer.assert_not_called()
                    self.assertFalse((self.folder / "versions.xml").exists())

    def test_other_files_and_addresses_are_refused(self):
        broken = self.folder / "broken.zip"
        broken.write_bytes(b"PK")
        with self.assertRaisesRegex(SystemExit, "is not a package"):
            self.run_script(broken)
        with self.assertRaisesRegex(SystemExit, "https://"):
            self.run_script(broken, address="http://example.org")

    def test_another_key_signs_nothing(self):
        package = self.package("first.zip", windows_program(0x8664), SUPublicEDKey="another")
        with patch.object(release, "signer", side_effect=self.stand_in) as signer, self.assertRaisesRegex(SystemExit, "expect another key"):
            self.run_script(package)
        self.assertEqual(signer.call_count, 1)

    @unittest.skipUnless(sys.platform == "darwin" and shutil.which("swift"), "ed25519-sign.swift needs CryptoKit")
    def test_the_signatures_are_those_of_the_key(self):
        key = self.folder / "key"
        self.key = release.signer("generate", key)
        packages = self.four()
        output = self.run_script(*packages, key=key)
        for package, enclosure in zip(packages, ElementTree.parse(output).iter("enclosure")):
            self.assertEqual(release.signer("verify", package, enclosure.get(NAMESPACE + "edSignature"), self.key), "Verified OK")
        content, trailer = output.read_text("utf-8").split("<!-- sparkle-signatures:\n")
        signed = self.folder / "content"
        signed.write_text(content, "utf-8", newline="\n")
        signature = trailer.splitlines()[0].removeprefix("edSignature: ")
        self.assertEqual(release.signer("verify", signed, signature, self.key), "Verified OK")


if __name__ == "__main__":
    unittest.main()
