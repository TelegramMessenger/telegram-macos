import io
import os
import plistlib
import shutil
import stat
import struct
import subprocess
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

    def package(self, name, program, *, program_root=None, extra_root=False, directory_entry=False, symlink=False, extra_files=(), **changes):
        information = {"CFBundleShortVersionString": "13.5", "CFBundleVersion": "283875", "SUFeedURL": "https://example.org/versions.xml", "SUPublicEDKey": self.key, **changes}
        path = self.folder / name
        root = name.split(".")[0]
        files = {
            f"{root}/Telegram_Strings.resources/Info.plist": b"another",
            f"{root}/Info.plist": plistlib.dumps({key: value for key, value in information.items() if value is not None}),
            f"{program_root or root}/{'Telegram.exe' if name.endswith('.zip') else 'Telegram.bin'}": program,
        }
        files.update({f"{root}/{name}": data for name, data in extra_files})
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
        files[f"{root}/Telegram"] = b'#!/bin/sh\nexec ./Telegram.bin "$@"\n'
        with tarfile.open(path, "w:gz") as archive:
            if directory_entry:
                directory = tarfile.TarInfo(root)
                directory.type = tarfile.DIRTYPE
                archive.addfile(directory)
            for file, data in files.items():
                member = tarfile.TarInfo(file)
                member.size = len(data)
                if file in (f"{root}/Telegram", f"{program_root or root}/Telegram.bin"):
                    member.mode = 0o755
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

    def linux_entrypoint_archive(self, entries):
        path = self.folder / "linux-entrypoint.tar.gz"
        information = {
            "CFBundleShortVersionString": "13.5", "CFBundleVersion": "283875",
            "SUFeedURL": "https://example.org/versions.xml", "SUPublicEDKey": self.key,
        }
        with tarfile.open(path, "w:gz") as archive:
            for name, data, mode in [("Info.plist", plistlib.dumps(information), 0o644)] + entries:
                member = tarfile.TarInfo("Telegram/" + name)
                member.mode = mode
                if data is None:
                    member.type = tarfile.DIRTYPE
                    archive.addfile(member)
                elif isinstance(data, tuple):
                    member.type = tarfile.LNKTYPE
                    member.linkname = data[0]
                    archive.addfile(member)
                else:
                    member.size = len(data)
                    archive.addfile(member, io.BytesIO(data))
        return path

    def test_linux_missing_or_unusable_entrypoints_refused_before_signing(self):
        launcher = b"#!/bin/sh\nexec ./Telegram.bin\n"
        binary = linux_program(62)
        good = [("Telegram", launcher, 0o755), ("Telegram.bin", binary, 0o755)]
        cases = [
            (good[1:], "regular Linux entry point Telegram"),
            ([("Telegram", ("Telegram/missing",), 0o755), good[1]], "regular Linux entry point Telegram"),
            (good + [("Telegram.bin", ("Telegram/missing",), 0o755)], "regular Linux entry point Telegram.bin"),
            ([("resources/Telegram", launcher, 0o755), good[1]], "regular Linux entry point Telegram"),
            ([("Telegram", None, 0o755), good[1]], "regular Linux entry point Telegram"),
            ([("Telegram", ("Telegram/missing",), 0o755), good[1]], "regular Linux entry point Telegram"),
            ([("Telegram", launcher, 0o644), good[1]], "Telegram without owner execute"),
            ([("Telegram", launcher, 0o645), good[1]], "Telegram without owner execute"),
            ([good[0], ("Telegram.bin", binary, 0o650)], "Telegram.bin without owner execute"),
            ([("Telegram", launcher, 0o100), good[1]], "Telegram without owner read"),
            (good + [("Telegram", launcher, 0o644)], "Telegram without owner execute"),
            (good + [("Telegram.bin", binary, 0o644)], "Telegram.bin without owner execute"),
            (good + [("Telegram.bin", None, 0o755)], "is not a package"),
            ([("target", launcher, 0o644), ("Telegram", ("Telegram/target",), 0o755), good[1]], "Telegram without owner execute"),
            (good + [("target", binary, 0o644), ("Telegram.bin", ("Telegram/target",), 0o755)], "Telegram.bin without owner execute"),
        ]
        for entries, error in cases:
            with self.subTest(entries=entries, error=error):
                package = self.linux_entrypoint_archive(entries)
                output = self.folder / "versions.xml"
                for previous in (None, b"previous feed"):
                    if previous is None:
                        output.unlink(missing_ok=True)
                    else:
                        output.write_bytes(previous)
                    with patch.object(release, "signer") as signer, self.assertRaisesRegex(SystemExit, error):
                        self.run_script(package)
                    signer.assert_not_called()
                    if previous is None:
                        self.assertFalse(output.exists())
                    else:
                        self.assertEqual(output.read_bytes(), previous)

    def test_linux_special_tar_members_refused_before_signing(self):
        launcher = b"#!/bin/sh\nexec ./Telegram.bin\n"
        binary = linux_program(62)
        good = [("Telegram", launcher, 0o755), ("Telegram.bin", binary, 0o755)]
        for kind in (tarfile.FIFOTYPE, tarfile.CHRTYPE, tarfile.BLKTYPE):
            with self.subTest(kind=kind):
                archive = self.linux_entrypoint_archive(good)
                with tarfile.open(archive, "r:gz") as source:
                    stored = [(member, source.extractfile(member).read()) for member in source]
                with tarfile.open(archive, "w:gz") as target:
                    for member, data in stored:
                        target.addfile(member, io.BytesIO(data))
                    special = tarfile.TarInfo("Telegram/resources/unexpected")
                    special.type = kind
                    target.addfile(special)
                output = self.folder / "versions.xml"
                for previous in (None, b"previous feed"):
                    with self.subTest(previous=previous):
                        if previous is None:
                            output.unlink(missing_ok=True)
                        else:
                            output.write_bytes(previous)
                        with patch.object(release, "signer", side_effect=self.stand_in) as signer, self.assertRaisesRegex(SystemExit, "unsupported special file Telegram/resources/unexpected"):
                            self.run_script(archive)
                        signer.assert_not_called()
                        if previous is None:
                            self.assertFalse(output.exists())
                        else:
                            self.assertEqual(output.read_bytes(), previous)

    def test_linux_architecture_comes_from_the_effective_binary_hardlink(self):
        for previous in ([], [("Telegram.bin", linux_program(62), 0o755)]):
            with self.subTest(previous_binary=bool(previous)):
                archive = self.linux_entrypoint_archive([
                    ("Telegram", b"#!/bin/sh\n", 0o755),
                    *previous,
                    ("Core", linux_program(183), 0o755),
                    ("Telegram.bin", ("Telegram/Core",), 0o644),
                ])
                self.assertEqual(release.read_package(archive)["system"], "linux-arm64")

    def test_linux_entrypoint_effective_regular_and_hardlink_modes(self):
        launcher = b"#!/bin/sh\nexec ./Telegram.bin\n"
        binary = linux_program(62)
        good = [("Telegram", launcher, 0o755), ("Telegram.bin", binary, 0o755)]
        cases = [
            [("Telegram", launcher, 0o500), ("Telegram.bin", binary, 0o100)],
            [("Telegram", binary, 0o100), good[1]],
            [("./Telegram", launcher, 0o755), good[1]],
            [("Telegram", launcher, 0o644), *good],
            good + [("Telegram.bin", binary, 0o755)],
            [("target", launcher, 0o755), ("Telegram", ("Telegram/target",), 0o644), good[1]],
            [("target", launcher, 0o755), ("middle", ("Telegram/target",), 0o644), ("Telegram", ("Telegram/middle",), 0o644), good[1]],
            [("target", launcher, 0o755), ("Telegram", ("Telegram/target",), 0o644), ("target", launcher, 0o644), good[1]],
            good + [("target", binary, 0o755), ("Telegram.bin", ("Telegram/target",), 0o644)],
        ]
        for entries in cases:
            with self.subTest(entries=entries):
                package = self.linux_entrypoint_archive(entries)
                with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    output = self.run_script(package)
                self.assertTrue(output.is_file())
                self.assertEqual(signer.call_args.args[0], "sign-feed")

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

    def test_feed_destination_needs_an_existing_output_directory(self):
        directory = self.folder / "missing"
        other_file = self.folder / "file"
        other_file.touch()
        for parent in (directory, other_file):
            with self.subTest(parent=parent.name), self.assertRaisesRegex(SystemExit, "feed output directory"):
                release.output_path(parent / "versions.xml", [])
        self.assertFalse(directory.exists())
        self.assertTrue(other_file.is_file())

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

    def test_linux_zip_refused_before_signing(self):
        launcher = b"#!/bin/sh\nexec ./Telegram.bin\n"
        output = self.folder / "versions.xml"
        windows = self.package("windows.zip", windows_program(0x8664))
        for machine, architecture, suffix in ((62, "x64", ".zip"), (183, "arm64", ".tar.gz")):
            valid = self.linux_entrypoint_archive([
                ("Telegram", launcher, 0o755), ("Telegram.bin", linux_program(machine), 0o755),
            ])
            invalid = self.folder / ("linux-" + architecture + suffix)
            with tarfile.open(valid) as source, zipfile.ZipFile(invalid, "w") as archive:
                for member in source:
                    entry = zipfile.ZipInfo(member.name)
                    entry.create_system = 3
                    entry.external_attr = (stat.S_IFREG | member.mode) << 16
                    archive.writestr(entry, source.extractfile(member).read())
            for previous in (None, b"previous feed"):
                with self.subTest(machine=machine, previous=previous):
                    if previous is None:
                        output.unlink(missing_ok=True)
                    else:
                        output.write_bytes(previous)
                    with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                        with self.assertRaisesRegex(SystemExit, "ZIP archive for Linux.*needs a tar archive"):
                            self.run_script(windows, invalid)
                        signer.assert_not_called()
                    if previous is None:
                        self.assertFalse(output.exists())
                    else:
                        self.assertEqual(output.read_bytes(), previous)

            with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                self.run_script(windows, valid)
            self.assertEqual([call.args[0] for call in signer.call_args_list],
                             ["public", "sign", "sign", "sign-feed"])
            enclosures = ElementTree.parse(output).findall("channel/item/enclosure")
            self.assertEqual([entry.get(NAMESPACE + "os") for entry in enclosures],
                             ["windows-x64", "linux-" + architecture])

            with zipfile.ZipFile(invalid, "a") as archive:
                archive.writestr("Telegram/.telegram-update-state", b"reserved")
            output.write_bytes(b"previous feed")
            with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                with self.assertRaisesRegex(SystemExit, "reserved update path"):
                    self.run_script(invalid)
                signer.assert_not_called()
            self.assertEqual(output.read_bytes(), b"previous feed")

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

    def test_unreadable_notes_stop_before_signing(self):
        package = self.package("first.tar.gz", linux_program(62))
        notes = self.folder / "notes.txt"
        output = self.folder / "versions.xml"
        output.write_bytes(b"previous")
        arguments = ["release.py", str(package), "--key", "key", "--notes", str(notes),
                     "--address", "https://example.org/files", "--output", str(output)]
        for data in (None, b"\xff"):
            if data is not None:
                notes.write_bytes(data)
            with self.subTest(data=data), patch.object(sys, "argv", arguments), patch.object(release, "signer") as signer:
                with self.assertRaisesRegex(SystemExit, "cannot read.*notes.txt"):
                    release.main()
                signer.assert_not_called()
                self.assertEqual(output.read_bytes(), b"previous")

    def test_feed_output_cannot_replace_the_key_or_notes(self):
        package = self.package("first.tar.gz", linux_program(62))
        key = self.folder / "key"
        notes = self.folder / "notes.txt"
        key.write_bytes(b"original")
        notes.write_bytes(b"original")
        for output in (key, notes):
            with self.subTest(output=output.name):
                arguments = ["release.py", str(package), "--key", str(key), "--notes", str(notes),
                             "--address", "https://example.org/files", "--output", str(output)]
                with patch.object(sys, "argv", arguments), patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    with self.assertRaisesRegex(SystemExit, "must not replace"):
                        release.main()
                    signer.assert_not_called()
                self.assertEqual(output.read_bytes(), b"original")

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

    def test_reserved_update_paths_are_refused_before_signing(self):
        output = self.folder / "versions.xml"
        for name, program in (("windows.zip", windows_program(0x8664)), ("linux.tar.gz", linux_program(62))):
            for file in (".telegram-update", ".TELEGRAM-UPDATE/state", ".telegram-update-new", "./.Telegram-Update/state", "/.telegram-update/state"):
                with self.subTest(name=name, file=file):
                    package = self.package(name, program, extra_files=[(file, b"not installation data")])
                    for previous in (None, b"previous feed"):
                        if previous is None:
                            output.unlink(missing_ok=True)
                        else:
                            output.write_bytes(previous)
                        with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                            with self.assertRaisesRegex(SystemExit, "reserved update path"):
                                self.run_script(package)
                            signer.assert_not_called()
                        if previous is None:
                            self.assertFalse(output.exists())
                        else:
                            self.assertEqual(output.read_bytes(), previous)

    def test_update_name_inside_a_resource_is_allowed(self):
        output = self.folder / "versions.xml"
        files = [("Resources/.telegram-update/data", b"resource"), (".telegram-updat", b"unrelated")]
        for name, program in (("windows.zip", windows_program(0x8664)), ("linux.tar.gz", linux_program(62))):
            with self.subTest(name=name):
                package = self.package(name, program, extra_files=files)
                with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    self.run_script(package)
                    self.assertEqual(signer.call_args.args[0], "sign-feed")
                self.assertTrue(output.is_file())

    def test_empty_update_named_directories_are_allowed(self):
        windows = self.package("windows.zip", windows_program(0x8664))
        with zipfile.ZipFile(windows, "a") as archive:
            archive.writestr("windows/.telegram-update/", b"")
        linux = self.linux_entrypoint_archive([
            ("Telegram", b"#!/bin/sh\n", 0o755),
            ("Telegram.bin", linux_program(62), 0o755),
            (".TELEGRAM-UPDATE", None, 0o755),
        ])
        for package in (windows, linux):
            with self.subTest(package=package):
                with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    self.run_script(package)
                    self.assertEqual(signer.call_args.args[0], "sign-feed")

    def test_reserved_zip_entry_classification_uses_directory_attributes(self):
        cases = [
            (3, (stat.S_IFDIR | 0o755) << 16, False, True),
            (0, 0x10, False, True),
            (3, ((stat.S_IFREG | 0o644) << 16) | 0x10, False, False),
            (3, 0x10, False, False),
            (10, 0x10, False, False),
            (0, (stat.S_IFDIR | 0o755) << 16, False, False),
            (3, (stat.S_IFREG | 0o644) << 16, True, True),
        ]
        for source, attributes, trailing_slash, is_directory in cases:
            with self.subTest(source=source, attributes=attributes, trailing_slash=trailing_slash):
                package = self.package("windows.zip", windows_program(0x8664))
                with zipfile.ZipFile(package, "a") as archive:
                    entry = zipfile.ZipInfo("windows/.telegram-update" + ("/" if trailing_slash else ""))
                    entry.create_system, entry.external_attr = source, attributes
                    archive.writestr(entry, b"")
                with patch.object(release, "signer", side_effect=self.stand_in) as signer:
                    if is_directory:
                        self.run_script(package)
                        self.assertEqual(signer.call_args.args[0], "sign-feed")
                    else:
                        with self.assertRaisesRegex(SystemExit, "reserved update path"):
                            self.run_script(package)
                        signer.assert_not_called()

    def test_reserved_tar_hardlink_is_refused_before_signing(self):
        package = self.linux_entrypoint_archive([
            ("Telegram", b"#!/bin/sh\n", 0o755),
            ("Telegram.bin", linux_program(62), 0o755),
            ("Resource", b"file data", 0o644),
            (".telegram-update/data", ("Telegram/Resource",), 0o644),
        ])
        with patch.object(release, "signer", side_effect=self.stand_in) as signer:
            with self.assertRaisesRegex(SystemExit, "reserved update path"):
                self.run_script(package)
            signer.assert_not_called()

    def test_parent_paths_are_refused_before_signing(self):
        for name, program in (("windows.zip", windows_program(0x8664)), ("linux.tar.gz", linux_program(62))):
            with self.subTest(name=name):
                package = self.package(name, program, extra_files=[("../outside", b"outside")])
                with patch.object(release, "signer") as signer, self.assertRaisesRegex(SystemExit, "is not a package"):
                    self.run_script(package)
                signer.assert_not_called()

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

    def test_conflicting_archive_file_types_are_refused_before_signing(self):
        zip_package = self.package("conflict.zip", windows_program(0x8664))
        with zipfile.ZipFile(zip_package, "a") as archive:
            directory = zipfile.ZipInfo("conflict/Telegram.exe/")
            directory.external_attr = 0x10
            archive.writestr(directory, b"")

        tar_package = self.folder / "conflict.tar.gz"
        information = {"CFBundleShortVersionString": "13.5", "CFBundleVersion": "283875",
                       "SUFeedURL": "https://example.org/versions.xml", "SUPublicEDKey": self.key}
        with tarfile.open(tar_package, "w:gz") as archive:
            for path, data, mode in [("conflict/Info.plist", plistlib.dumps(information), 0o644),
                                     ("conflict/Telegram", b"#!/bin/sh\n", 0o755),
                                     ("conflict/Telegram.bin", linux_program(62), 0o755)]:
                member = tarfile.TarInfo(path)
                member.mode, member.size = mode, len(data)
                archive.addfile(member, io.BytesIO(data))
            directory = tarfile.TarInfo("conflict/Info.plist")
            directory.type = tarfile.DIRTYPE
            archive.addfile(directory)

        for package in (zip_package, tar_package):
            with self.subTest(package=package.name), patch.object(release, "signer", side_effect=self.stand_in) as signer:
                with self.assertRaisesRegex(SystemExit, "is not a package"):
                    self.run_script(package)
                signer.assert_not_called()
        self.assertFalse((self.folder / "versions.xml").exists())

    def test_a_file_instead_of_the_app_directory_is_refused_before_signing(self):
        package = self.folder / "root-file.tar.gz"
        information = {"CFBundleShortVersionString": "13.5", "CFBundleVersion": "283875",
                       "SUFeedURL": "https://example.org/versions.xml", "SUPublicEDKey": self.key}
        entries = [("Telegram", b"file", 0o644), ("Telegram/Info.plist", plistlib.dumps(information), 0o644),
                   ("Telegram/Telegram", b"#!/bin/sh\n", 0o755), ("Telegram/Telegram.bin", linux_program(62), 0o755)]
        with tarfile.open(package, "w:gz") as archive:
            for name, data, mode in entries:
                member = tarfile.TarInfo(name)
                member.mode, member.size = mode, len(data)
                archive.addfile(member, io.BytesIO(data))
        with patch.object(release, "signer") as signer, self.assertRaisesRegex(SystemExit, "is not a package"):
            self.run_script(package)
        signer.assert_not_called()

    def test_other_files_and_addresses_are_refused(self):
        broken = self.folder / "broken.zip"
        broken.write_bytes(b"PK")
        with self.assertRaisesRegex(SystemExit, "is not a package"):
            self.run_script(broken)
        for address in ("http://example.org", "https:///packages", "https://example.org/packages?token=test",
                        "https://example.org/packages#", "https://a b.example.org/packages"):
            with self.subTest(address=address), self.assertRaisesRegex(SystemExit, "https://"):
                self.run_script(broken, address=address)

    def test_download_address_checks_the_port_before_reading_the_archive(self):
        archive = self.folder / "missing.tar.gz"
        key = self.folder / "missing.key"
        output = self.folder / "versions.xml"
        for address, expected in (
            ("https://example.invalid:65536/builds", None),
            ("https://example.invalid:abc/builds", None),
            ("https://[::1]:65536/builds", None),
            ("https://example.org/builds?test=1", None),
            ("https://example.org/builds#item", None),
            ("https://example.org/builds", "https://example.org/builds/"),
            ("https://example.org:8443/builds///", "https://example.org:8443/builds/"),
            ("https://[::1]:8443/builds", "https://[::1]:8443/builds/"),
        ):
            with self.subTest(address=address):
                result = subprocess.run(
                    [sys.executable, "-B", str(Path(release.__file__)), str(archive),
                     "--key", str(key), "--address", address, "--output", str(output)],
                    capture_output=True, text=True, timeout=5,
                )
                self.assertEqual(result.returncode, 1)
                if expected is None:
                    self.assertIn("--address must name an https:// folder", result.stderr)
                    self.assertNotIn(str(archive), result.stderr)
                else:
                    self.assertIn(f"{archive} does not exist", result.stderr)
                    self.assertEqual(release.download_folder(address), expected)
                self.assertFalse(output.exists())

    def test_linux_missing_version_field_refused_before_signing(self):
        output = self.folder / "versions.xml"
        for field in ("CFBundleVersion", "CFBundleShortVersionString"):
            with self.subTest(field=field):
                archive = self.package("Telegram-linux-x86_64.tar.gz", linux_program(62), **{field: None})
                command = [sys.executable, "-B", release.__file__, str(archive), "--key", str(self.folder / "absent.key"),
                           "--address", "https://example.org/files", "--output", str(output)]
                result = subprocess.run(command, capture_output=True, text=True)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stderr.strip(), f"{archive} is missing {field} in Info.plist")
                self.assertFalse(output.exists())

    def test_missing_archive_reports_its_path(self):
        missing = self.folder / "Telegram-linux-aarch64.tar.gz"
        with self.assertRaises(SystemExit) as result:
            release.read_package(missing)
        self.assertEqual(str(result.exception), f"{missing} does not exist")

    def test_linux_invalid_metadata_shape_refused_before_signing(self):
        output = self.folder / "versions.xml"
        output.write_bytes(b"previous feed")
        for field, value in ((None, ["Telegram"]), ("CFBundleVersion", ["283875"]),
                             ("CFBundleShortVersionString", " "), ("SUFeedURL", ["https://example.org"])):
            with self.subTest(field=field):
                if field is None:
                    archive = self.package("Telegram-linux-x86_64.tar.gz", linux_program(62),
                                           extra_files=(("Info.plist", plistlib.dumps(value)),))
                    diagnostic = "invalid Info.plist: expected a dictionary"
                else:
                    archive = self.package("Telegram-linux-x86_64.tar.gz", linux_program(62), **{field: value})
                    diagnostic = f"invalid {field} in Info.plist: expected a nonempty string"
                command = [sys.executable, "-B", release.__file__, str(archive), "--key", str(self.folder / "absent.key"),
                           "--address", "https://example.org/files", "--output", str(output)]
                result = subprocess.run(command, capture_output=True, text=True, timeout=5)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stderr.strip(), f"{archive} has an {diagnostic}")
                self.assertEqual(output.read_bytes(), b"previous feed")

    def test_another_key_signs_nothing(self):
        package = self.package("first.zip", windows_program(0x8664), SUPublicEDKey="another")
        with patch.object(release, "signer", side_effect=self.stand_in) as signer, self.assertRaisesRegex(SystemExit, "expect another key"):
            self.run_script(package)
        self.assertEqual(signer.call_count, 1)

    def test_a_missing_signer_tool_is_reported_without_a_traceback(self):
        with patch.object(release.subprocess, "run", side_effect=FileNotFoundError(2, "swift")):
            with self.assertRaisesRegex(SystemExit, "cannot run swift"):
                release.signer("public", self.key)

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
